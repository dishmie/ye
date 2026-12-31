; ==============================================================================
; modules/Palette.ahk - 个人命令面板 (Win11 PowerToys Run 浅色 Fluent 风格)
;
; 热键:
;   大写键(F13)+Alt+Space    打开 / 关闭命令面板
;
; 能力:
;   1. 模糊搜索并执行 ye 全部模块功能, 兼作热键速查表 (输入 ? 看全部)
;   2. 实时行内计算器:  =1920*0.75+32  /  2**10  /  sqrt(144)  /  0xff+1
;   3. 日期/时间混合加减与求差: +1d 2h30m / 1d -30m / 2026-12-25 16:30 + 1d 2h / 18:30 - 09:15
;   4. Unix 时间戳互转: ts  /  ts 1700000000  /  ts 2026-12-13 21:00:00
;   5. 剪贴板/文本编解码: b64 / b64d / url / urld (留空参数自动读剪贴板)
;
; 导航:
;   大写+j/k/g/gg 或 ↑/↓ 或 Ctrl+J/K 或滚轮   上下选行 (中文输入法组合态自动放行)
;   大写+h/l/0/4                              移动搜索框光标
;   Enter / 双击行                            执行命令或复制结果
;   大写+Alt+Enter                            用当前桌面覆盖输入名称的布局
;   单击行右侧开关                           启用 / 禁用该功能与热键
;   Esc / 失焦                                关闭
; ==============================================================================

class Palette {
    static gui          := ""
    static edSearch     := ""
    static canvas       := ""      ; 全窗体 GDI+ 双缓冲画布 (物理像素 1:1 抗锯齿)
    static prevHwnd     := 0
    static items        := []      ; 当前展示的行对象列表
    static selIdx       := 0       ; 当前选中行 (1-based)
    static hoverIdx     := 0       ; 当前鼠标悬停行 (1-based)
    static scrollTop    := 1       ; 视口首行索引 (1-based)
    static maxVisible   := 5       ; 最多同时显示 5 条紧凑双行卡片
    static commands     := []
    static disabledOnly := false
    static lastQuery := ""
    static renderedQuery := ""
    static offsetTimer := () => Palette.TickOffset()

    ; 物理像素布局缓存 (每次 Open 按当前 DPI 计算)
    static dpiScale := 1.0
    static winW := 0, winH := 0, winX := 0, winY := 0
    static padX := 0, padY := 0, searchH := 0, listTop := 0, rowH := 0, footerH := 0

    static msgHandlers := Map()

    static Start() {
        this.lastQuery := IniRead(Features.path, "Palette", "LastQuery", "")
        Gdip.Startup()
        this.InitCommands()
        this.msgHandlers := Map(
            0x0006, ObjBindMethod(this, "OnActivate"),
            0x000F, ObjBindMethod(this, "OnPaint"),
            0x0014, ObjBindMethod(this, "OnEraseBkgnd"),
            0x0200, ObjBindMethod(this, "OnMouseMove"),
            0x0201, ObjBindMethod(this, "OnLButtonDown"),
            0x0203, ObjBindMethod(this, "OnLButtonDblClk"),
            0x020A, ObjBindMethod(this, "OnMouseWheel")
        )

        HotIf (*) => Nav.HasAltChord()
        Hotkey "Space",  (*) => this.Toggle()
        Hotkey "!Space", (*) => this.Toggle()
        HotIf()

        ; 仅当命令面板激活且输入法未处于组合态时才接管导航与回车
        HotIf (*) => Palette.IsNavReady()
        Hotkey "^Space",     (*) => ToggleSearchIme(this.edSearch)
        Hotkey "Down",        (*) => this.MoveSelection(1)
        Hotkey "Up",          (*) => this.MoveSelection(-1)
        Hotkey "^j",          (*) => this.MoveSelection(1)
        Hotkey "^k",          (*) => this.MoveSelection(-1)
        Hotkey "^n",          (*) => this.MoveSelection(1)
        Hotkey "^p",          (*) => this.MoveSelection(-1)
        Hotkey "Enter",       (*) => this.OnEnter()
        Hotkey "NumpadEnter", (*) => this.OnEnter()
        if Config.Modules.Get("Layout", false) {
            loop 12
                Hotkey "F" A_Index, (key) => this.QuickLayout(StrLower(key))
            ; Alt 先按时系统仍能看到 Alt。大写键先按时由普通回车分支读取 Nav.altHeld。
            HotIf (*) => Nav.HasAltChord() && Palette.IsNavReady()
            for key in ["!Enter", "!NumpadEnter"]
                Hotkey key, (*) => this.OnEnter()
        }
        HotIf()
    }

    static InitCommands() {
        this.commands := [
            { id: "Layout.Manager", icon: "▦", color: "0D9488", title: "工作区窗口布局管理",      desc: "管理、预览、恢复或删除已保存的桌面布局", hotkey: "大写+Alt+O", alias: "layout", kw: "layout workspace window buju paiban chuangkou", needPrev: false, run: () => Layout.OpenManager() },
            { id: "Indicator.Toggle", icon: "⇄", color: "39C5BB", title: "切换 Life / Work 模式",   desc: "切换状态图标和 Win+2/3 程序组", hotkey: "Ctrl+Alt+F11", alias: "work", kw: "mode life work indicator qiehuan moshi 恢复布局 显示 隐藏 大小 缩放 show hide size resize scale",       needPrev: false, run: () => Indicator.Toggle() },
            { id: "Layout.Save", icon: "💾", color: "2563EB", title: "保存当前桌面布局快照",    desc: "自定义名称记录所有可见窗口的位置与状态", hotkey: "Save", alias: "sf", kw: "sf layout save snapshot baocun buju kuaizhao",     needPrev: false, run: () => Layout.SavePrompt() },
            { id: "Layout.Left", icon: "◧", color: "0284C7", title: "窗口贴靠: 左半屏",        desc: "将上一个活动窗口精准对齐到左半屏",     hotkey: "Left 50%",    kw: "snap left half fenping zuobanping buju",        needPrev: true,  run: () => Layout.SnapActive(0, 0, 0.5, 1, "左半屏") },
            { id: "Layout.Right", icon: "◨", color: "0284C7", title: "窗口贴靠: 右半屏",        desc: "将上一个活动窗口精准对齐到右半屏",     hotkey: "Right 50%",   kw: "snap right half fenping youbanping buju",       needPrev: true,  run: () => Layout.SnapActive(0.5, 0, 0.5, 1, "右半屏") },
            { id: "Layout.Center", icon: "▣", color: "0284C7", title: "窗口贴靠: 居中大窗",      desc: "将上一个活动窗口居中并设为 76%×84%",   hotkey: "Center",      kw: "snap center juzhong fenping buju",              needPrev: true,  run: () => Layout.SnapActive(0.12, 0.08, 0.76, 0.84, "居中大窗") },
            { id: "Layout.Max", icon: "❐", color: "0284C7", title: "窗口最大化 / 还原",       desc: "切换上一个活动窗口的最大化状态",       hotkey: "Max",         kw: "maximize restore zuidahua huanyuan chuangkou",  needPrev: true,  run: () => Layout.ToggleMaximizeActive() },
            { id: "Layout.Next", icon: "⇄", color: "0284C7", title: "窗口移到下一块显示器",    desc: "保持相对比例跨屏移动上一个活动窗口",   hotkey: "Next Mon",    kw: "monitor screen next kuaping xianshiqi",         needPrev: true,  run: () => Layout.MoveActiveToNextMonitor() },
            { id: "PortCheck.Open", icon: "⚡", color: "2563EB", title: "端口占用查询",            desc: "查端口/进程详情与命令行，支持一键强杀", hotkey: "Alt+Shift+P",   kw: "port netstat pid kill duankou",                needPrev: false, run: () => PortCheck.Open() },
            { id: "ShutdownTimer.Open", icon: "⏰", color: "7C3AED", title: "定时关机 / 重启",         desc: "支持倒计时 (30min) 与指定时间 (23:30)", hotkey: "大写+F4",       kw: "shutdown reboot timer guanji chongqi dingshi", needPrev: false, run: () => ShutdownTimer.Open() },
            { id: "ShutdownTimer.Cancel", icon: "⏹", color: "EF4444", title: "取消定时关机 / 重启",     desc: "执行 shutdown -a 撤销计划任务",       hotkey: "shutdown -a",   kw: "shutdown cancel abort quxiao guanji chongqi reboot", needPrev: false, run: () => ShutdownTimer.CancelTask() },
            { id: "SnipOcr.Pin", icon: "✂", color: "0D9488", title: "框选贴图 (Pin 置顶)",     desc: "框选屏幕区域钉成可缩放置顶悬浮窗",    hotkey: "大写+F1",       kw: "pin snipaste tietu jietu clip f1",             needPrev: false, run: () => SnipOcr.BeginSelect("pin") },
            { id: "SnipOcr.Ocr", icon: "🔍", color: "D97706", title: "框选离线 OCR 取字",       desc: "优先 RapidOCR，自动回退 Windows OCR",   hotkey: "大写+O",        kw: "ocr text shibie quzi wenzi",                   needPrev: false, run: () => SnipOcr.BeginSelect("ocr") },
            { id: "SnipOcr.Clear", icon: "⌫", color: "64748B", title: "关闭全部屏幕贴图",        desc: "一键清除所有置顶贴图悬浮窗",          hotkey: "",              kw: "pin close clear tietu guanbi",                 needPrev: false, run: () => SnipOcr.CloseAllPins() },
            { id: "RegexGen.Open", icon: ".*", color: "4F46E5", title: "正则生成器",              desc: "批量词生成 AND / OR 正则并复制",      hotkey: "Alt+Shift+R",   kw: "regex zhengze shengcheng",                     needPrev: false, run: () => RegexGen.Open() },
            { id: "Nav.Top", icon: "📌", color: "0EA5E9", title: "窗口置顶 / 取消置顶",     desc: "切换上一个活动窗口 AlwaysOnTop",      hotkey: "大写+T",        kw: "top topmost pin zhiding chuangkou",            needPrev: true,  run: () => Nav.ToggleAlwaysOnTop() },
            { id: "Nav.ResetAlpha", icon: "◈", color: "0284C7", title: "还原窗口透明度 (100%)",   desc: "大写+Alt+滚轮调节透明度，中键还原",          hotkey: "大写+Alt+中键",     kw: "alpha opacity transparent touming",            needPrev: true,  run: () => Nav.ResetAlpha() },
            { id: "Nav.Mic", icon: "🔇", color: "EF4444", title: "切换麦克风静音",          desc: "静音 / 开启系统默认录音与通信麦",     hotkey: "大写+Q",        kw: "mic mute audio maikefeng jingyin",             needPrev: false, run: () => Nav.ToggleMicMute() },
            { id: "Nav.Awake", icon: "☕", color: "D97706", title: "切换防休眠 (保持亮屏)",   desc: "阻止系统休眠与自动息屏",              hotkey: "大写+A",        kw: "awake caffeine sleep fangxiumian liangping",   needPrev: false, run: () => Nav.ToggleAwake() },
            { id: "Nav.Clip", icon: "📷", color: "2563EB", title: "Windows 自带截图",        desc: "拉起系统截图工具 (ms-screenclip)",    hotkey: "大写+S",        kw: "screenshot snip clip jietu",                   needPrev: true,  run: () => Nav.ScreenClip() },
            { id: "Sms.Fetch", icon: "💬", color: "0284C7", title: "手动抓取短信验证码",      desc: "通过 adb 读取手机最新短信验证码",     hotkey: "Ctrl+Alt+F9",   kw: "sms otp adb duanxin yanzhengma",               needPrev: false, run: () => Sms.Fetch(true) },
            { id: "Sms.Listen", icon: "📡", color: "0284C7", title: "开 / 关短信验证码监听",   desc: "后台定时轮询手机验证码",              hotkey: "大写+F9",       kw: "sms listen watch duanxin jianting",            needPrev: false, run: () => Sms.Toggle() },
            { id: "Basic.Hugo", icon: "✍", color: "059669", title: "新建 Hugo 博文",          desc: "在博客目录执行 hugo new posts/...",   hotkey: "Alt+Shift+N",   kw: "hugo blog post bowen xinjian",                 needPrev: false, run: () => Basic.NewHugoPost() },
            { id: "Basic.Code", icon: "{}", color: "6366F1", title: "修复剪贴板代码块",        desc: "剥离外层表格/引用包装并粘贴",         hotkey: "大写+F7",       kw: "code block markdown xiufu daimakuai",          needPrev: true,  run: () => Basic.FixCodeBlock() },
            { id: "Nav.Slash", icon: "/", color: "0D9488", title: "统一为正斜杠 /", desc: "优先替换选中文本，无选区时转换剪贴板", hotkey: "大写+Alt+/", kw: "slash path xiegang 路径", needPrev: true, run: () => SlashText.Run("/") },
            { id: "Nav.Backslash", icon: "\", color: "0D9488", title: "统一为反斜杠 \", desc: "优先替换选中文本，无选区时转换剪贴板", hotkey: "大写+Alt+\", kw: "backslash path fanxiegang 路径", needPrev: true, run: () => SlashText.Run("\") },
            { id: "Nav.InvertSlash", icon: "/\", color: "0D9488", title: "斜杠取反", desc: "逐个互换 / 和 \，优先处理选区，其次剪贴板", hotkey: "大写+Alt+I", kw: "invert swap slash path xiegang qufan 路径 反斜杠", needPrev: true, run: () => SlashText.Run("invert") },
            { id: "Basic.Wifi", icon: "📶", color: "EA580C", title: "重置 AX211 网卡",         desc: "提权运行 fix_wifi.bat 修复网络",      hotkey: "大写+F8",       kw: "wifi network reset wangluo wangka",            needPrev: false, run: () => Basic.FixWifi() },
            { id: "Nav.Interval", icon: "🖱", color: "64748B", title: "设置鼠标连点间隔",        desc: "修改 大写+V 连点毫秒间隔",            hotkey: "大写+M",        kw: "click autoclick interval liandian",            needPrev: false, run: () => Nav.SetClickInterval() },
            { id: "Nav.Date", icon: "📅", color: "0D9488", title: "复制今日日期",            desc: "复制 YYYY/MM/DD 到剪贴板",            hotkey: "大写+Alt+.",        kw: "date today riqi jintian",                      needPrev: false, run: () => this.CopyVal(A_YYYY "/" A_MM "/" A_DD, "已复制日期") },
            { id: "Nav.Time", icon: "🕒", color: "0D9488", title: "复制当前时间",            desc: "复制 HH:MM:SS 到剪贴板",              hotkey: "大写+Alt+,",        kw: "time now shijian",                             needPrev: false, run: () => this.CopyVal(A_Hour ":" A_Min ":" A_Sec, "已复制时间") },
            { id: "Palette.Config", icon: "⚙", color: "475569", title: "打开 config.ahk",         desc: "编辑 ye 模块开关与配置参数",          hotkey: "",              kw: "config settings peizhi",                       needPrev: false, run: () => Run(A_ScriptDir "\config.ahk") },
            { id: "Palette.Folder", icon: "📁", color: "D97706", title: "打开 ye 脚本目录",        desc: "在资源管理器中打开项目文件夹",        hotkey: "",              kw: "folder dir explorer mulu wenjianjia",          needPrev: false, run: () => Run('explorer.exe "' A_ScriptDir '"') },
            { id: "Palette.Reload", icon: "↻", color: "0D9488", title: "重载 ye 脚本",            desc: "重新加载所有模块与配置",              hotkey: "Ctrl+Alt+R",    kw: "reload restart chongzai",                      needPrev: false, run: () => Reload() }
        ]

        ; 仅有快捷键的功能只能点击右侧开关管理。
        this.commands.Push({id: "Nav.Tap", title: "单键大写", alias: "大写", hotkey: "大写键", icon: "⚙"
                          , color: "64748B", kw: "capslock caps lock tap daxie danjian F13"
                          , desc: "轻点切换大小写，关闭后仍可按住使用组合键"})
        this.AddSwitch("Nav.Move", "方向移动与行首行尾", "大写+H/J/K/L/0/4", "move hjkl")
        this.AddSwitch("Nav.Jump", "跳到文末或文首", "大写+G/GG", "jump gg")
        this.AddSwitch("Nav.LeftClick", "鼠标左键单击", "大写+F", "left click")
        this.AddSwitch("Nav.RightClick", "鼠标右键单击", "大写+E", "right click")
        this.AddSwitch("Nav.AutoClick", "鼠标连点", "大写+V", "autoclick liandian")
        this.AddSwitch("Nav.Center", "鼠标归中", "大写+R", "mouse center")
        this.AddSwitch("Nav.Tabs", "切换上一个 / 下一个标签页", "大写+, / .", "ctrl shift tab")
        this.AddSwitch("Nav.Copy", "复制选区", "大写+Y", "copy")
        this.AddSwitch("Nav.Paste", "粘贴", "大写+P", "paste")
        this.AddSwitch("Nav.Alpha", "调节窗口透明度", "大写+Alt+滚轮", "alpha opacity touming")
        this.AddSwitch("Nav.Brightness", "调节屏幕亮度", "大写+; / '", "brightness liangdu")
        this.AddSwitch("Nav.Volume", "调节系统音量", "大写+[ / ]", "volume yinliang")
        this.AddSwitch("Nav.Kill", "双击强杀当前窗口", "大写+X", "kill")
        this.AddSwitch("Basic.Scroll", "横向滚动", "Alt+滚轮", "horizontal scroll")
        this.AddSwitch("Basic.Undo", "撤销", "Alt+Backspace", "undo")
        this.AddSwitch("Basic.Redo", "重做", "Alt+Y", "redo")
        this.AddSwitch("Basic.FixedClick", "点击固定坐标", "Alt+; / '", "click")
        this.AddSwitch("Basic.WinX", "打开系统快捷菜单", "Alt+U", "win x")
        this.AddSwitch("Basic.Close", "关闭当前窗口", "Alt+4", "close")
        for key in Config.Apps["life"]
            this.AddSwitch("AppSwitch.Switch" key, "按模式切换程序 " key, "Win+" key, "app switch")
        this.AddTool("Palette.Calc", "行内计算器", "=", "calc jisuan")
        this.AddTool("Palette.Timestamp", "时间戳转换", "ts", "timestamp")
        this.AddTool("Palette.Base64", "Base64 编解码", "b64 / b64d", "base64")
        this.AddTool("Palette.Url", "URL 编解码", "url / urld", "url")
    }

    static AddTool(id, title, syntax, kw) {
        prefix := StrSplit(syntax, " ")[1]
        this.commands.Push({id: id, title: title, hotkey: syntax, kw: kw, icon: "⌨", prefix: prefix
                          , color: "0D9488", desc: "回车在搜索框填入 " prefix})
    }

    static AddSwitch(id, title, hotkey, kw) {
        this.commands.Push({id: id, title: title, hotkey: hotkey, kw: kw, icon: "⚙"
                          , color: "64748B", desc: "使用快捷键操作 · 点击右侧开关禁用"})
    }

    static Toggle() {
        if IsObject(this.gui)
            this.Close()
        else
            this.Open()
    }

    static Open() {
        this.Close()
        Gdip.Startup()
        this.prevHwnd := WinExist("A")

        s := A_ScreenDPI / 96.0
        this.dpiScale := s
        this.padX     := Round(14 * s)
        this.padY     := Round(14 * s)
        this.searchH  := Round(48 * s)
        this.listTop  := this.padY + this.searchH + Round(10 * s)
        this.rowH     := Round(52 * s)
        this.footerH  := Round(28 * s)
        this.winW     := Round(680 * s)

        ; 按最大可见 7 行的高度算正中基准 Y, 后续列表动态伸缩时搜索框顶部位置纹丝不动
        maxH := this.CalcWinHeight(this.maxVisible)
        MonitorGetWorkArea(, &waL, &waT, &waR, &waB)
        this.winX := waL + ((waR - waL - this.winW) // 2)
        this.winY := waT + ((waB - waT - maxH) // 2)
        this.winH := maxH

        ; -DPIScale: 窗口坐标与 GDI+ 物理画布 1:1 精确对齐, 高 DPI 下零模糊零偏移
        g := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +Border", "ye Command Palette")
        g.BackColor := "FAFAFA"
        g.MarginX := 0
        g.MarginY := 0

        ; 搜索框内嵌在 GDI+ 绘制的圆角白色搜索条内 (左侧留给矢量放大镜图标)
        g.SetFont("s14", "Microsoft YaHei")
        edX := this.padX + Round(42 * s)
        edY := this.padY + Round(10 * s)
        edW := this.winW - edX - this.padX - Round(14 * s)
        edH := this.searchH - Round(20 * s)
        ed  := g.Add("Edit", "x" edX " y" edY " w" edW " h" edH " BackgroundFFFFFF c18181B -E0x200")
        UseDirectInput(ed)
        ed.Value := this.lastQuery
        ed.OnEvent("Change", (*) => this.Refresh())
        ; EM_SETCUEBANNER = 0x1501: 空输入时显示浅灰提示词
        cue := "搜索命令、=算式、ts 时间戳、b64/url 编解码..."
        SendMessage(0x1501, true, StrPtr(cue), ed.Hwnd)

        g.OnEvent("Escape", (*) => this.OnEscape())
        g.OnEvent("Close",  (*) => this.Close())

        this.gui          := g
        this.edSearch     := ed
        this.disabledOnly := false
        this.hoverIdx     := 0
        this.scrollTop    := 1

        ; Win11 原生大圆角 + 精致浅灰边框 (COLORREF 0x00DCDCDC)
        try {
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 33, "UInt*", 2, "UInt", 4)
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 34, "UInt*", 0x00DCDCDC, "UInt", 4)
        }

        for msg, fn in this.msgHandlers
            OnMessage(msg, fn)

        if Config.Modules.Get("ShutdownTimer", false)
            ShutdownTimer.SyncScheduled()

        this.Refresh(false)
        g.Show("x" this.winX " y" this.winY " w" this.winW " h" this.winH)
        this.Paint()
        ed.Focus()
        SendMessage(0xB1, 0, -1, ed.Hwnd) ; 全选上次输入
    }

    static Close(*) {
        Critical
        if !IsObject(this.gui)
            return
        SetTimer this.offsetTimer, 0
        for msg, fn in this.msgHandlers
            OnMessage(msg, fn, 0)
        if IsObject(this.canvas) {
            Gdip.FreeLayered(this.canvas)
            this.canvas := ""
        }
        if !this.disabledOnly && !(this.lastQuery == this.edSearch.Value) {
            this.lastQuery := this.edSearch.Value
            try IniWrite('"' this.lastQuery '"', Features.path, "Palette", "LastQuery")
        }
        try this.gui.Destroy()
        this.gui          := ""
        this.edSearch     := ""
        this.items        := []
        this.selIdx       := 0
        this.hoverIdx     := 0
        this.scrollTop    := 1
    }

    static CalcWinHeight(rowCount) {
        vis := Min(this.maxVisible, Max(1, rowCount))
        return this.listTop + vis * this.rowH + this.footerH + Round(6 * this.dpiScale)
    }

    static EnsureCanvas(w, h) {
        if IsObject(this.canvas) {
            if (this.canvas.w = w && this.canvas.h = h)
                return this.canvas
            Gdip.FreeLayered(this.canvas)
            this.canvas := ""
        }
        this.canvas := Gdip.CreateLayered(w, h)
        return this.canvas
    }

    static AccentHex() {
        try return (Indicator.Mode = "work") ? Config.Indicator.colorWork : Config.Indicator.colorLife
        return "39C5BB"
    }

    ; ==========================================================================
    ; PowerToys Run Fluent 浅色 GDI+ 绘制
    ; ==========================================================================
    static Paint() {
        Critical
        if !IsObject(this.gui)
            return
        hwnd := this.gui.Hwnd
        if !hwnd
            return
        s := this.dpiScale
        w := this.winW
        h := this.winH
        L := this.EnsureCanvas(w, h)

        ; 1. 整体清爽浅色卡片底
        Gdip.Clear(L, 0xFFFAFAFA)

        ; 2. 顶部圆角搜索条 (纯白填充 + 细腻描边 + 矢量放大镜)
        sbX := this.padX, sbY := this.padY, sbW := w - this.padX * 2, sbH := this.searchH
        r   := 8 * s
        Gdip.FillRoundRect(L, 0xFFFFFFFF, sbX, sbY, sbW, sbH, r)
        Gdip.DrawRoundRect(L, 0xFFC8CDD5, Max(1.0, 1.1 * s), sbX + 0.5, sbY + 0.5, sbW - 1, sbH - 1, r)

        ; 矢量放大镜图标 (高 DPI 锐利不发虚)
        mgR  := 6.5 * s
        mgCx := sbX + 21 * s
        mgCy := sbY + sbH / 2 - 1 * s
        penW := Max(1.4, 1.7 * s)
        Gdip.DrawEllipse(L, 0xFF71717A, penW, mgCx - mgR, mgCy - mgR, mgR * 2, mgR * 2)
        Gdip.DrawLine(L, 0xFF71717A, penW, mgCx + mgR * 0.72, mgCy + mgR * 0.72, mgCx + mgR * 1.48, mgCy + mgR * 1.48)

        ; 3. 结果卡片列表 (双行布局: 图标 + 粗体标题 / 浅灰副标题 + 右侧键帽热键)
        cnt := this.items.Length
        if (cnt = 0) {
            Gdip.DrawText(L, this.disabledOnly ? "没有符合条件的已禁用功能" : "未找到匹配的命令或算式", 0xFF94A3B8
                        , this.padX, this.listTop, w - this.padX * 2, this.rowH
                        , "Microsoft YaHei", 13 * s, 0, 1, 1)
        } else {
            vis := Min(this.maxVisible, cnt - this.scrollTop + 1)
            accentArgb := Gdip.Argb(this.AccentHex(), 255)
            hasScroll  := (cnt > this.maxVisible)
            rightPad   := hasScroll ? Round(16 * s) : Round(10 * s)

            loop vis {
                idx  := this.scrollTop + A_Index - 1
                item := this.items[idx]
                ry   := this.listTop + (A_Index - 1) * this.rowH
                isSel := (idx = this.selIdx)
                isHov := (idx = this.hoverIdx)

                cardX := Round(10 * s)
                cardW := w - cardX - rightPad
                cardH := this.rowH - Round(4 * s)
                cardY := ry + Round(2 * s)

                if isSel {
                    ; Win11 PowerToys 标志性柔灰圆角选中底 + 左侧主题色竖胶囊
                    Gdip.FillRoundRect(L, 0xFFECEFF4, cardX, cardY, cardW, cardH, 7 * s)
                    pillH := Round(22 * s)
                    pillW := Max(3.0, 3.5 * s)
                    Gdip.FillRoundRect(L, accentArgb, cardX + Round(2 * s), cardY + (cardH - pillH) / 2, pillW, pillH, pillW / 2)
                } else if isHov {
                    Gdip.FillRoundRect(L, 0xFFF3F5F8, cardX, cardY, cardW, cardH, 7 * s)
                }

                ; 左侧图标 (柔色圆角微底 + 彩色/清晰符号)
                icoBox := Round(34 * s)
                icoX   := cardX + Round(14 * s)
                icoY   := cardY + (cardH - icoBox) / 2
                icoCol := item.HasOwnProp("color") ? item.color : this.AccentHex()
                icoCh  := item.HasOwnProp("icon")  ? item.icon  : "•"
                Gdip.FillRoundRect(L, Gdip.Argb(icoCol, isSel ? 34 : 20), icoX, icoY, icoBox, icoBox, 8 * s)
                icoFont := (StrLen(icoCh) <= 2 && RegExMatch(icoCh, "^[\x21-\x7E]+$")) ? "Consolas" : "Segoe UI Emoji"
                icoPx   := (icoFont = "Consolas") ? (13 * s) : (15 * s)
                Gdip.DrawText(L, icoCh, Gdip.Argb(icoCol, 240), icoX, icoY, icoBox, icoBox, icoFont, icoPx, 1, 1, 1)

                hasSwitch := this.HasSwitch(item)
                enabled := !hasSwitch || Features.Enabled(item.id)
                sy := cardY + (cardH - 18 * s) / 2
                if hasSwitch {
                    sx := this.SwitchLeft()
                    this.DrawSwitch(L, sx, sy, enabled)
                    cardW := sx - cardX
                    if this.HasVisSwitch(item) {
                        if this.HasLayoutSwitch(item) {
                            lx := this.LayoutSwitchLeft()
                            this.DrawSwitch(L, lx, sy, Layout.restoreOnSwitch)
                            Gdip.DrawText(L, "恢复布局", 0xFF475569, lx - 60*s, sy, 56*s, 18*s, "Microsoft YaHei", 11*s, 0, 2, 1)
                        }
                        Gdip.DrawText(L, "启用", 0xFF475569, sx - 36*s, sy, 32*s, 18*s, "Microsoft YaHei", 11*s, 0, 2, 1)
                        vx := this.VisSwitchLeft(item)
                        this.DrawSwitch(L, vx, sy, Indicator.visible)
                        Gdip.DrawText(L, "显示", 0xFF475569, vx - 36*s, sy, 32*s, 18*s, "Microsoft YaHei", 11*s, 0, 2, 1)
                        szBtn := this.SizeBtnRect(item, cardY, cardH)
                        Gdip.FillRoundRect(L, 0xFFE0F2F1, szBtn.x, szBtn.y, szBtn.w, szBtn.h, 5 * s)
                        Gdip.DrawRoundRect(L, 0xFF99F6E4, Max(1.0, 1.0 * s), szBtn.x + 0.5, szBtn.y + 0.5, szBtn.w - 1, szBtn.h - 1, 5 * s)
                        Gdip.DrawText(L, Indicator.size "px", 0xFF0F766E, szBtn.x, szBtn.y, szBtn.w, szBtn.h, "Microsoft YaHei", 10.5 * s, 1, 1, 1)
                        cardW := szBtn.x - cardX
                    } else if this.HasLayoutSwitch(item) {
                        lx := this.LayoutSwitchLeft()
                        this.DrawSwitch(L, lx, sy, Layout.restoreOnSwitch)
                        Gdip.DrawText(L, "恢复布局", 0xFF475569, lx - 62*s, sy, 56*s, 18*s, "Microsoft YaHei", 11*s, 0, 2, 1)
                        Gdip.DrawText(L, "启用", 0xFF475569, sx - 37*s, sy, 31*s, 18*s, "Microsoft YaHei", 11*s, 0, 2, 1)
                        cardW := lx - 62*s - cardX
                    }
                }
                ; 右侧键帽徽章 (kbd pill)
                hkW := 0
                if (item.hotkey != "") {
                    m := Gdip.MeasureText(L, item.hotkey, "Microsoft YaHei", 10.5 * s, 0, 0)
                    hkW := Ceil(m.w + 16 * s)
                    hkH := Round(22 * s)
                    hkX := cardX + cardW - hkW - Round(8 * s)
                    hkY := cardY + (cardH - hkH) / 2
                    Gdip.FillRoundRect(L, isSel ? 0xFFFFFFFF : 0xFFF1F5F9, hkX, hkY, hkW, hkH, 5 * s)
                    Gdip.DrawRoundRect(L, 0xFFD8DEE8, Max(1.0, 1.0 * s), hkX + 0.5, hkY + 0.5, hkW - 1, hkH - 1, 5 * s)
                    Gdip.DrawText(L, item.hotkey, 0xFF475569, hkX, hkY, hkW, hkH, "Microsoft YaHei", 10.5 * s, 0, 1, 1)
                }

                ; 标题 + 副标题 (PowerToys 双行层次)
                tx := icoX + icoBox + Round(13 * s)
                tw := cardX + cardW - tx - (hkW > 0 ? hkW + Round(12 * s) : Round(14 * s))
                Gdip.DrawText(L, item.title, enabled ? 0xFF18181B : 0xFF71717A, tx, cardY + Round(5 * s),  tw, Round(21 * s)
                            , "Microsoft YaHei", 13.5 * s, isSel ? 1 : 0, 0, 1)
                desc := item.desc
                descColor := 0xFF71717A
                if enabled && item.HasOwnProp("id") && Config.Modules.Get("ShutdownTimer", false)
                 && (item.id = "ShutdownTimer.Open" || item.id = "ShutdownTimer.Cancel") {
                    sd := ShutdownTimer.GetStatusDisplay(false)
                    if sd.active {
                        desc := (item.id = "ShutdownTimer.Cancel") ? (sd.shortText " · 回车撤销") : sd.shortText
                        descColor := Gdip.Argb(sd.color, 235)
                    }
                }
                Gdip.DrawText(L, enabled ? desc : "已禁用 · 点击右侧开关重新启用", descColor, tx, cardY + Round(27 * s), tw, Round(17 * s)
                            , "Microsoft YaHei", 11.0 * s, 0, 0, 1)
            }

            ; 4. 极细圆角滚动条 (仅超出 7 行时出现)
            if hasScroll {
                trackX := w - Round(9 * s)
                trackY := this.listTop + Round(4 * s)
                trackH := this.maxVisible * this.rowH - Round(8 * s)
                thumbH := Max(Round(26 * s), Round(trackH * this.maxVisible / cnt))
                ratio  := (this.scrollTop - 1) / Max(1, cnt - this.maxVisible)
                thumbY := trackY + Round((trackH - thumbH) * ratio)
                Gdip.FillRoundRect(L, 0xFFCBD5E1, trackX, thumbY, Round(4 * s), thumbH, 2 * s)
            }
        }

        ; 5. 底部分割线 + 轻量提示
        ftY := h - this.footerH - Round(2 * s)
        Gdip.DrawLine(L, 0xFFEAECEF, Max(1.0, 1.0 * s), this.padX, ftY, w - this.padX, ftY)
        hintTxt := "↑↓ 选行   ·   回车或双击执行命令   ·   点击右侧开关启用或禁用   ·   Esc 关闭"
        Gdip.DrawText(L, hintTxt, 0xFF64748B, this.padX, ftY, w - this.padX * 2 - 106*s, this.footerH
                    , "Microsoft YaHei", 11 * s, 0, 0, 1)
        filterX := w - this.padX - 100*s
        Gdip.FillRoundRect(L, 0xFFE0F2F1, filterX, ftY + 3*s, 100*s, this.footerH - 6*s, 6*s)
        Gdip.DrawText(L, this.disabledOnly ? "显示全部" : "查看已禁用", 0xFF0F766E, filterX, ftY, 100*s, this.footerH
                    , "Microsoft YaHei", 11 * s, 1, 1, 1)

        ; 一次性 BitBlt 到窗口 DC (仅重绘非 Edit 区域, 零闪烁)
        if (!IsObject(this.gui) || !IsObject(L))
            return
        hdc := DllCall("user32\GetDC", "Ptr", hwnd, "Ptr")
        if hdc {
            DllCall("gdi32\BitBlt", "Ptr", hdc, "Int", 0, "Int", 0, "Int", w, "Int", h
                  , "Ptr", L.hdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
            DllCall("user32\ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
        }
        ; 确保 Edit 文本框始终在最上层清晰重绘
        if IsObject(this.edSearch)
            DllCall("user32\InvalidateRect", "Ptr", this.edSearch.Hwnd, "Ptr", 0, "Int", 0)
    }

    ; ==========================================================================
    ; 窗口消息与交互
    ; ==========================================================================
    static OnPaint(wParam, lParam, msg, hwnd) {
        if (IsObject(this.gui) && hwnd = this.gui.Hwnd) {
            ps := Buffer(A_PtrSize = 8 ? 72 : 64, 0)
            DllCall("user32\BeginPaint", "Ptr", hwnd, "Ptr", ps, "Ptr")
            this.Paint()
            DllCall("user32\EndPaint", "Ptr", hwnd, "Ptr", ps)
            return 0
        }
    }

    static OnEraseBkgnd(wParam, lParam, msg, hwnd) {
        if (IsObject(this.gui) && hwnd = this.gui.Hwnd)
            return 1
    }

    static OnActivate(wParam, lParam, msg, hwnd) {
        if (IsObject(this.gui) && hwnd = this.gui.Hwnd && (wParam & 0xFFFF) = 0)
            SetTimer () => this.Close(), -10
    }

    static OnEscape(*) {
        if this.IsImeComposing()
            return
        this.Close()
    }

    static IsImeComposing(editCtrl := this.edSearch) {
        if !IsObject(editCtrl)
            return false
        ; 实时查询组合串，避免漏掉输入法结束消息后回车和 Esc 一直失效。
        hIMC := DllCall("imm32\ImmGetContext", "Ptr", editCtrl.Hwnd, "Ptr")
        if !hIMC
            return false
        compLen := DllCall("imm32\ImmGetCompositionStringW", "Ptr", hIMC, "UInt", 0x0008, "Ptr", 0, "UInt", 0, "Int")
        DllCall("imm32\ImmReleaseContext", "Ptr", editCtrl.Hwnd, "Ptr", hIMC)
        return (compLen > 0)
    }

    static IsNavReady() {
        return IsObject(this.gui) && WinActive("ahk_id " this.gui.Hwnd) && !this.IsImeComposing()
    }

    static HitTestRow(py) {
        if (this.items.Length = 0 || py < this.listTop)
            return 0
        rel := (py - this.listTop) // this.rowH
        if (rel < 0 || rel >= this.maxVisible)
            return 0
        idx := this.scrollTop + rel
        return (idx >= 1 && idx <= this.items.Length) ? idx : 0
    }

    static OnMouseMove(wParam, lParam, msg, hwnd) {
        if (!IsObject(this.gui) || hwnd != this.gui.Hwnd)
            return
        py := (lParam >> 16) & 0xFFFF
        if (py >= 0x8000)
            py -= 0x10000
        hit := this.HitTestRow(py)
        if (hit != this.hoverIdx) {
            this.hoverIdx := hit
            this.Paint()
        }
    }

    static DrawSwitch(L, x, y, enabled) {
        s := this.dpiScale
        Gdip.FillRoundRect(L, enabled ? 0xFF0D9488 : 0xFF94A3B8, x, y, 34*s, 18*s, 9*s)
        Gdip.FillEllipse(L, 0xFFFFFFFF, x + (enabled ? 18 : 2)*s, y + 2*s, 14*s, 14*s)
    }

    ; hotkey 字段也展示 Save 等命令名。按实际绑定判断，轻点由 F13 松开事件单独处理。
    static HasSwitch(item) {
        return item.HasOwnProp("id") && (Features.bindings.Has(item.id) || item.id = "Nav.Tap")
    }

    static HasLayoutSwitch(item) {
        return item.HasOwnProp("id") && item.id = "Indicator.Toggle" && Config.Modules.Get("Layout", false)
    }

    static HasVisSwitch(item) {
        return item.HasOwnProp("id") && item.id = "Indicator.Toggle"
    }

    static LayoutSwitchLeft() => this.SwitchLeft() - 78*this.dpiScale

    static VisSwitchLeft(item) {
        s := this.dpiScale
        return this.HasLayoutSwitch(item) ? (this.LayoutSwitchLeft() - 102*s) : (this.SwitchLeft() - 78*s)
    }

    static SizeBtnRect(item, cardY := 0, cardH := 0) {
        s := this.dpiScale
        w := Round(48 * s)
        h := Round(22 * s)
        x := this.VisSwitchLeft(item) - Round(36 * s) - Round(6 * s) - w
        y := cardY + (cardH - h) / 2
        return { x: x, y: y, w: w, h: h }
    }

    static IsLayoutHit(idx, px) {
        return this.HasLayoutSwitch(this.items[idx]) && px >= this.LayoutSwitchLeft() - 60*this.dpiScale
            && px <= this.LayoutSwitchLeft() + 38*this.dpiScale
    }

    static IsVisHit(idx, px) {
        item := this.items[idx]
        if !this.HasVisSwitch(item)
            return false
        vx := this.VisSwitchLeft(item)
        return px >= vx - 36*this.dpiScale && px <= vx + 38*this.dpiScale
    }

    static IsSizeBtnHit(idx, px) {
        item := this.items[idx]
        if !this.HasVisSwitch(item)
            return false
        r := this.SizeBtnRect(item)
        return px >= r.x - 2*this.dpiScale && px <= r.x + r.w + 2*this.dpiScale
    }

    static SwitchLeft() => this.winW - Round(62 * this.dpiScale)

    static IsSwitchHit(idx, px) {
        return this.HasSwitch(this.items[idx]) && px >= this.SwitchLeft() - 4*this.dpiScale
            && px <= this.SwitchLeft() + 38*this.dpiScale
    }

    static ToggleItem(item) {
        if !this.HasSwitch(item)
            return
        try Features.Toggle(item.id)
        catch as e {
            ShowTip("功能开关更新失败：" e.Message, 2500, "FF4D4F")
            return
        }
        if this.disabledOnly
            this.Refresh()
        else
            this.Paint()
    }

    static OnLButtonDown(wParam, lParam, msg, hwnd) {
        if (!IsObject(this.gui) || hwnd != this.gui.Hwnd)
            return
        px := lParam & 0xFFFF
        py := (lParam >> 16) & 0xFFFF
        if (py >= 0x8000)
            py -= 0x10000
        if (py >= this.winH - this.footerH - Round(2*this.dpiScale)
         && px >= this.winW - this.padX - 100*this.dpiScale && px <= this.winW - this.padX) {
            this.disabledOnly := !this.disabledOnly
            this.edSearch.Value := ""
            this.Refresh()
            this.edSearch.Focus()
            return 0
        }
        hit := this.HitTestRow(py)
        if (hit > 0) {
            if this.IsSizeBtnHit(hit, px) {
                this.Close()
                SetTimer () => Indicator.OpenResizePanel(), -1
                return 0
            } else if this.IsVisHit(hit, px) {
                Indicator.ToggleVisible(false)
                this.Paint()
            } else if this.IsLayoutHit(hit, px) {
                try Layout.ToggleRestoreOnSwitch()
                catch as e
                    ShowTip("布局设置保存失败：" e.Message, 2500, "FF4D4F")
                this.Paint()
            } else if this.IsSwitchHit(hit, px)
                this.ToggleItem(this.items[hit])
            else
                this.SetSelected(hit)
            if IsObject(this.edSearch)
                this.edSearch.Focus()
            return 0
        }
    }

    static OnLButtonDblClk(wParam, lParam, msg, hwnd) {
        if (!IsObject(this.gui) || hwnd != this.gui.Hwnd)
            return
        px := lParam & 0xFFFF
        py := (lParam >> 16) & 0xFFFF
        if (py >= 0x8000)
            py -= 0x10000
        hit := this.HitTestRow(py)
        if (hit > 0) {
            if this.IsSwitchHit(hit, px) || this.IsLayoutHit(hit, px) || this.IsVisHit(hit, px) || this.IsSizeBtnHit(hit, px)
                return 0
            this.selIdx := hit
            SetTimer () => this.RunSelected(true), -1
            return 0
        }
    }

    static OnMouseWheel(wParam, lParam, msg, hwnd) {
        if !IsObject(this.gui)
            return
        if (hwnd != this.gui.Hwnd && (!IsObject(this.edSearch) || hwnd != this.edSearch.Hwnd))
            return
        delta := (wParam >> 16) & 0xFFFF
        if (delta >= 0x8000)
            delta -= 0x10000
        this.MoveSelection(delta > 0 ? -1 : 1)
        return 0
    }

    static SetSelected(idx) {
        if (this.items.Length = 0)
            return
        idx := Min(this.items.Length, Max(1, idx))
        this.selIdx := idx
        if (idx < this.scrollTop)
            this.scrollTop := idx
        else if (idx >= this.scrollTop + this.maxVisible)
            this.scrollTop := idx - this.maxVisible + 1
        this.Paint()
    }

    static MoveSelection(delta) {
        if (this.items.Length = 0)
            return
        cnt  := this.items.Length
        next := (this.selIdx > 0) ? (this.selIdx + delta) : 1
        if (next < 1)
            next := cnt
        else if (next > cnt)
            next := 1
        this.SetSelected(next)
    }

    static HasLiveShutdownItem() {
        if !Config.Modules.Get("ShutdownTimer", false)
            return false
        sd := ShutdownTimer.GetStatusDisplay(false)
        if !sd.hasCountdown
            return false
        for item in this.items {
            if item.HasOwnProp("id") && (item.id = "ShutdownTimer.Open" || item.id = "ShutdownTimer.Cancel")
                return true
        }
        return false
    }

    ; 时间更新只替换首行，避免每秒把用户选中的命令重置到第一行。
    static TickOffset() {
        Critical
        if !IsObject(this.gui) || !this.items.Length
            return
        if !(this.renderedQuery == Trim(this.edSearch.Value))
            return this.Refresh()
        liveTime := this.items[1].HasOwnProp("liveTime")
        if liveTime {
            res := this.EvalInlineTools(this.items[1].liveTime)
            if res.Length {
                this.items[1] := res[1]
                liveTime := this.items[1].HasOwnProp("liveTime")
            } else {
                liveTime := false
            }
        }
        liveShut := this.HasLiveShutdownItem()
        this.Paint()
        if (liveTime || liveShut)
            SetTimer this.offsetTimer, -(1000 - A_MSec)
    }

    static Refresh(repaint := true) {
        ; 同一个 Change 回调执行期间，AHK 可能丢弃后续 Change 事件。
        ; 从读取输入到更新列表保持不可中断，让快速连打的输入排队处理。
        Critical
        if !IsObject(this.edSearch)
            return
        raw  := Trim(this.edSearch.Value)
        list := []

        toolItems := this.disabledOnly ? [] : this.EvalInlineTools(raw)
        ; 仅在显示相对时间或活跃的定时关机倒计时时，按下一秒的边界重新计算。
        liveTime := toolItems.Length && toolItems[1].HasOwnProp("liveTime")
        for it in toolItems
            list.Push(it)

        ; 计算结果固定在最前面，其余命令单独按匹配度排序。
        if !toolItems.Length || liveTime || toolItems[1].HasOwnProp("numericResult") {
            pool := this.BuildCommandPool()
            if (raw = "" || raw = "?") {
                for cmd in pool
                    list.Push(cmd)
            } else {
                scored := []
                qLow := StrLower(raw)
                for cmd in pool {
                    sc := this.FuzzyScore(raw, cmd.title " " cmd.desc " " cmd.kw " " cmd.hotkey)
                    ; 精确匹配命令或别名优先于模糊匹配
                    if (cmd.hotkey = qLow || (cmd.HasOwnProp("alias") && cmd.alias = qLow))
                        sc += 1000
                    if (sc > 0)
                        scored.Push({ score: sc, cmd: cmd })
                }
                this.SortScored(scored)
                for s in scored
                    list.Push(s.cmd)
            }
        }

        this.renderedQuery := raw
        this.items     := list
        this.selIdx    := (list.Length > 0) ? 1 : 0
        this.hoverIdx  := 0
        this.scrollTop := 1

        SetTimer this.offsetTimer, (liveTime || this.HasLiveShutdownItem()) ? -(1000 - A_MSec) : 0

        ; 根据结果条数动态调整窗口高度 (1~7 行), 顶部坐标保持不变
        newH := this.CalcWinHeight(list.Length)
        if (newH != this.winH) {
            this.winH := newH
            if repaint && IsObject(this.gui)
                WinMove(this.winX, this.winY, this.winW, this.winH, this.gui.Hwnd)
        }
        if repaint
            this.Paint()
    }

    static BuildCommandPool() {
        pool := []
        for cmd in this.commands {
            module := StrSplit(cmd.id, ".", , 2)[1]
            if Config.Modules.Get(module, false) && (!this.disabledOnly || (this.HasSwitch(cmd) && !Features.Enabled(cmd.id)))
                pool.Push(cmd)
        }
        return pool
    }

    static OnEnter() {
        if Nav.capsDown && Config.Modules.Get("Layout", false) {
            Nav.capsUsed := true
            this.QuickLayout(this.edSearch.Value, Nav.HasAltChord())
        } else
            this.RunSelected()
    }

    static QuickLayout(name, overwrite := false) {
        name := Trim(name)
        if name = "" || InStr(name, "]") || InStr(name, "[") {
            ShowTip("请输入不含方括号的布局名称", 1600, "FF4D4F")
            return
        }
        this.Close()
        try {
            if overwrite
                Layout.Save(name, , true)
            else
                Layout.RestoreOrSave(name)
        } catch as e
            ShowTip("布局操作失败：" e.Message, 2200, "FF4D4F")
    }

    static RunSelected(fromDoubleClick := false) {
        ; 快速输入后立即回车时，最后一次 Change 可能仍在排队。
        if IsObject(this.edSearch) && !(this.renderedQuery == Trim(this.edSearch.Value)) {
            this.Refresh()
            if fromDoubleClick  ; 列表已变，不能把双击转给新的首行。
                return
        }
        if (this.items.Length = 0)
            return
        idx := this.selIdx
        if (!idx || idx > this.items.Length)
            return

        item := this.items[idx]
        if item.HasOwnProp("prefix") {
            this.edSearch.Value := item.prefix " "
            this.Refresh()
            this.edSearch.Focus()
            pos := StrLen(this.edSearch.Value)
            SendMessage(0xB1, pos, pos, this.edSearch.Hwnd) ; EM_SETSEL，光标移到末尾
            return
        }
        if !item.HasOwnProp("run")
            return
        if this.HasSwitch(item) && !Features.Enabled(item.id) {
            ShowTip("此功能已禁用，请先点击右侧开关启用", 1500)
            return
        }
        prev := this.prevHwnd
        this.Close()

        if (item.HasOwnProp("needPrev") && item.needPrev && prev && WinExist("ahk_id " prev)) {
            try WinActivate("ahk_id " prev)
            Sleep 45
        }
        try item.run.Call()
        catch as e
            ShowTip("命令执行失败: " e.Message, 2200, "FF4D4F")
    }

    static CopyVal(val, msg := "已复制") {
        A_Clipboard := val
        ShowTip(msg ": " (StrLen(val) > 50 ? SubStr(val, 1, 50) "..." : val), 1800)
    }

    ; ==========================================================================
    ; 行内工具引擎: 计算器 / 时间戳 / Base64 / URL 编解码
    ; ==========================================================================
    static EvalInlineTools(raw, now := A_Now) {
        if (raw = "")
            return []

        if RegExMatch(raw, "i)^ts(?:\s+(.*))?$", &m)
            return this.ToolTimestamp(Trim(m[1]))

        if RegExMatch(raw, "i)^b64(d?)(?:\s+(.*))?$", &m) {
            isDec := (StrLower(m[1]) = "d")
            arg   := m[2] != "" ? m[2] : A_Clipboard
            return this.ToolBase64(arg, isDec, m[2] = "")
        }

        if RegExMatch(raw, "i)^url(d?)(?:\s+(.*))?$", &m) {
            isDec := (StrLower(m[1]) = "d")
            arg   := m[2] != "" ? m[2] : A_Clipboard
            return this.ToolUrl(arg, isDec, m[2] = "")
        }

        explicitCalc := SubStr(raw, 1, 1) = "="
        expr := explicitCalc ? Trim(SubStr(raw, 2)) : raw
        ; 日期/时间混合加减（支持相对当前时间、指定日期/时间基准、以及两时间求差）
        dtRes := this.EvalDateTimeExpr(expr, now, explicitCalc, raw)
        if dtRes.Length
            return dtRes
        numericInput := RegExMatch(expr, "i)^(?:\d+(?:\.\d+)?|0x[0-9a-f]+)$")
        formula := RegExMatch(expr, "[+\-*/%^()]") && RegExMatch(expr, "^[\d\s.+\-*/%^()a-zA-Z_,]+$")
        if expr != "" && (explicitCalc || numericInput || formula) {
            res := this.EvalMath(expr)
            if res.ok {
                valStr := this.FormatNumber(res.val)
                out := [{
                    icon: "=", color: "0D9488",
                    title: valStr, numericResult: true,
                    desc:  "计算结果 (回车复制)",
                    hotkey: "Calc",
                    needPrev: false,
                    run: this.MakeCopyAction(valStr, "已复制计算结果")
                }]
                if (explicitCalc && res.val = Floor(res.val) && Abs(res.val) <= 0x7FFFFFFFFFFFF) {
                    hexStr := Format("0x{:X}", Integer(res.val))
                    out.Push({
                        icon: "0x", color: "6366F1",
                        title: hexStr,
                        desc:  "十六进制 (回车复制)",
                        hotkey: "Hex",
                        needPrev: false,
                        run: this.MakeCopyAction(hexStr, "已复制 Hex")
                    })
                    binStr := this.FormatBinary(Integer(res.val))
                    out.Push({
                        icon: "0b", color: "2563EB",
                        title: binStr,
                        desc: "二进制 (回车复制)",
                        hotkey: "Bin",
                        needPrev: false,
                        run: this.MakeCopyAction(binStr, "已复制二进制")
                    })
                }
                return out
            } else if explicitCalc {
                return [{ icon: "=", color: "EF4444", title: "算式未完成或有误", desc: res.err, hotkey: "Calc", needPrev: false, run: () => "" }]
            }
        }
        return []
    }

    static MakeCopyAction(val, label) {
        return () => this.CopyVal(val, label)
    }

    static FormatBinary(value) {
        n := Abs(value)
        bits := ""
        loop {
            bits := (n & 1) bits
            n >>= 1
        } until n = 0
        return (value < 0 ? "-0b" : "0b") bits
    }

    ; 先合并年月并对齐月末，再加减周和天。
    static AddMonths(stamp, months) {
        index := Integer(SubStr(stamp, 1, 4)) * 12 + Integer(SubStr(stamp, 5, 2)) - 1 + months
        if index < 1601 * 12 || index >= 10000 * 12
            throw ValueError()
        year := index // 12
        month := Mod(index, 12) + 1
        day := Min(Integer(SubStr(stamp, 7, 2)), this.DaysInMonth(year, month))
        return Format("{:04d}{:02d}{:02d}", year, month, day) SubStr(stamp, 9)
    }

    static DaysInMonth(y, m) {
        static days := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        if (m = 2 && (Mod(y, 400) = 0 || (Mod(y, 4) = 0 && Mod(y, 100) != 0)))
            return 29
        return days[m]
    }

    ; 解析显式日期/时间字面量: YYYY-MM-DD[ HH:mm[:ss]] / MM/DD HH:mm[:ss] / HH:mm[:ss] / now|today|date|time
    static ParseDateTimeLiteral(str, now := A_Now, allowShortDate := false, defaultDate := "") {
        s := Trim(StrReplace(StrReplace(str, "：", ":"), "／", "/"))
        if (s = "")
            return ""
        low := StrLower(s)
        if (low = "now")
            return { ts: now, kind: "datetime", isNow: true, label: FormatTime(now, "yyyy-MM-dd HH:mm:ss") }
        baseDate := (defaultDate != "") ? defaultDate : SubStr(now, 1, 8)
        if (low = "today" || low = "date")
            return { ts: SubStr(now, 1, 8) "000000", kind: "date", isNow: true, label: FormatTime(now, "yyyy/MM/dd") }
        if (low = "time")
            return { ts: baseDate SubStr(now, 9), kind: "time", isNow: true, label: FormatTime(now, "HH:mm:ss") }

        if RegExMatch(s, "^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:\s+(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?)?$", &m) {
            y := Integer(m[1]), mo := Integer(m[2]), d := Integer(m[3])
            if (y < 1601 || y > 9999 || mo < 1 || mo > 12 || d < 1 || d > this.DaysInMonth(y, mo))
                return ""
            hasT := (m[4] != "")
            hh := hasT ? Integer(m[4]) : 0
            mi := hasT ? Integer(m[5]) : 0
            ss := (hasT && m[6] != "") ? Integer(m[6]) : 0
            if (hh > 23 || mi > 59 || ss > 59)
                return ""
            ts := Format("{:04d}{:02d}{:02d}{:02d}{:02d}{:02d}", y, mo, d, hh, mi, ss)
            return {
                ts: ts, kind: hasT ? "datetime" : "date", isNow: false,
                label: hasT ? FormatTime(ts, "yyyy-MM-dd HH:mm:ss") : FormatTime(ts, "yyyy/MM/dd")
            }
        }
        if RegExMatch(s, "^(\d{1,2})[-/](\d{1,2})\s+(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?$", &m) {
            y := Integer(SubStr(baseDate, 1, 4)), mo := Integer(m[1]), d := Integer(m[2])
            if (mo < 1 || mo > 12 || d < 1 || d > this.DaysInMonth(y, mo))
                return ""
            hh := Integer(m[3]), mi := Integer(m[4]), ss := (m[5] != "") ? Integer(m[5]) : 0
            if (hh > 23 || mi > 59 || ss > 59)
                return ""
            ts := Format("{:04d}{:02d}{:02d}{:02d}{:02d}{:02d}", y, mo, d, hh, mi, ss)
            return { ts: ts, kind: "datetime", isNow: false, label: FormatTime(ts, "yyyy-MM-dd HH:mm:ss") }
        }
        if (allowShortDate && RegExMatch(s, "^(\d{1,2})/(\d{1,2})$", &m)) {
            y := Integer(SubStr(baseDate, 1, 4)), mo := Integer(m[1]), d := Integer(m[2])
            if (mo < 1 || mo > 12 || d < 1 || d > this.DaysInMonth(y, mo))
                return ""
            ts := Format("{:04d}{:02d}{:02d}000000", y, mo, d)
            return { ts: ts, kind: "date", isNow: false, label: FormatTime(ts, "yyyy/MM/dd") }
        }
        if RegExMatch(s, "^(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?$", &m) {
            hh := Integer(m[1]), mi := Integer(m[2]), ss := (m[3] != "") ? Integer(m[3]) : 0
            if (hh > 23 || mi > 59 || ss > 59)
                return ""
            ts := baseDate Format("{:02d}{:02d}{:02d}", hh, mi, ss)
            return { ts: ts, kind: "time", isNow: false, label: FormatTime(ts, "HH:mm:ss") }
        }
        return ""
    }

    ; 解析由 y/mo/w/d/h/min/m/s 组成的日期/时间混合偏移串。
    ; 首段默认加法，后续沿用最近的正负号。省略单位时按年→月→周→天→时→分→秒递推。
    static ParseOffsetTokens(expr) {
        static units := Map(
            "y", 1, "yr", 1, "yrs", 1, "year", 1, "years", 1,
            "mo", 2, "mos", 2, "month", 2, "months", 2,
            "w", 3, "wk", 3, "wks", 3, "week", 3, "weeks", 3,
            "d", 4, "day", 4, "days", 4,
            "h", 5, "hr", 5, "hrs", 5, "hour", 5, "hours", 5,
            "min", 6, "mins", 6, "minute", 6, "minutes", 6, "m", 6,
            "s", 7, "sec", 7, "secs", 7, "second", 7, "seconds", 7
        )
        static factors := [0, 0, 604800, 86400, 3600, 60, 1]
        static maxSpan := DateDiff("99991231235959", "16010101000000", "Seconds")
        static tokRe := "i)\G([+-]?)\s*(\d+(?:\.\d+)?)?\s*(years?|yrs?|months?|mos?|weeks?|wks?|days?|hours?|hrs?|minutes?|mins?|seconds?|secs?|[ywdhms])?\s*"

        s := Trim(expr)
        if (s = "")
            return ""
        pos := 1
        len := StrLen(s)
        months := 0
        seconds := 0
        sign := 1
        unit := 0
        hasDate := false
        hasTime := false
        while pos <= len {
            if !RegExMatch(s, tokRe, &part, pos) || !part.Len
                return ""
            ; 末尾单个符号保留预览，连续符号不能占用一个隐式单位。
            if (part[2] = "" && part[3] = "") {
                if (unit && pos + part.Len > len)
                    break
                return ""
            }
            if part[3] != "" {
                nextUnit := units.Get(StrLower(part[3]), 0)
                if !nextUnit
                    return ""
                ; 字母连写只接受降序，避免截走 sms / shu 等菜单搜索词。
                if unit && part[1] = "" && part[2] = "" && nextUnit <= unit
                    return ""
                unit := nextUnit
            } else if unit && unit < 7 {
                unit++
            } else {
                return ""
            }
            ; Number() 对超长整数字符串会回绕，先用浮点数检查范围。
            val := part[2] = "" ? 0.0 : Float(part[2])
            if part[1] != ""
                sign := part[1] = "-" ? -1 : 1
            if (unit <= 4)
                hasDate := true
            else
                hasTime := true
            if (unit <= 2) {
                delta := val * (unit = 1 ? 12 : 1)
                if (delta > 120000)
                    throw ValueError()
                months += sign * delta
            } else {
                delta := val * factors[unit]
                if (delta > maxSpan)
                    throw ValueError()
                seconds += sign * delta
            }
            pos += part.Len
        }

        ; 年月合计后取整月，剩余小数月按 30 天折算。所有片段合并后只舍入一次。
        months := Round(months, 10)
        whole := months < 0 ? Ceil(months) : Floor(months)
        ; 先消除十进制小数相减在半秒边界的浮点误差（如 1.4s - 0.9s）。
        seconds := Round(Round(seconds + (months - whole) * 2592000, 8))
        return { months: whole, seconds: seconds, hasDate: hasDate, hasTime: hasTime || Mod(seconds, 86400) != 0 }
    }

    static FormatDiffDuration(absSec) {
        if (absSec = 0)
            return "0秒"
        rem := absSec
        parts := []
        for item in [{ u: "天", v: 86400 }, { u: "小时", v: 3600 }, { u: "分", v: 60 }, { u: "秒", v: 1 }] {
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

    static DateTimeError(detail := "请检查日期、时分秒和闰年") {
        return [{icon: "🕒", color: "EF4444", title: "日期或时间无效", desc: detail, hotkey: "Time"}]
    }

    ; 两边共用同一套字面量。先解析信息更完整的一边，另一边沿用它的年份或日期。
    static TimeDifference(left, right, now, liveKey) {
        rightFirst := RegExMatch(right, "^\d{4}[-/]") || RegExMatch(left, "i)^(?:time|\d{1,2}:)")
        first := this.ParseDateTimeLiteral(rightFirst ? right : left, now, true)
        if !IsObject(first)
            return this.DateTimeError()
        second := this.ParseDateTimeLiteral(rightFirst ? left : right, now, true, SubStr(first.ts, 1, 8))
        if !IsObject(second)
            return this.DateTimeError()

        diffSec := DateDiff(first.ts, second.ts, "Seconds") * (rightFirst ? -1 : 1)
        absSec := Abs(diffSec)
        title := (diffSec < 0 ? "-" : "") this.FormatDiffDuration(absSec)
        if (absSec = 0)
            desc := "时间相同   ·   回车复制"
        else if (Mod(absSec, 86400) = 0)
            desc := "共 " (absSec // 86400) " 天 (" (absSec // 3600) " 小时)   ·   回车复制"
        else if (absSec >= 3600)
            desc := "共 " this.FormatNumber(Round(absSec / 3600, 2)) " 小时 (" absSec " 秒)   ·   回车复制"
        else
            desc := "共 " this.FormatNumber(Round(absSec / 60, 2)) " 分钟 (" absSec " 秒)   ·   回车复制"
        item := {
            icon: "Δ", color: "7C3AED", hotkey: "Diff",
            title: title, desc: desc, needPrev: false, run: this.MakeCopyAction(title, "已复制时间差")
        }
        if (first.isNow || second.isNow)
            item.liveTime := liveKey
        return [item]
    }

    static EvalDateTimeExpr(expr, now := A_Now, explicitCalc := false, liveKey := "") {
        static shortDate := "^\d{1,2}/\d{1,2}$"
        static clock := "\d{1,2}:\d{1,2}(?::\d{1,2})?"
        ; 同一个日期的分隔符必须一致，避免把 1000/2-3 当成日期。
        static fullDate := "\d{4}(?:-\d{1,2}-\d{1,2}|/\d{1,2}/\d{1,2})"
        static literal := "(?:" fullDate "(?:\s+" clock ")?|"
            . "\d{1,2}[-/]\d{1,2}\s+" clock "|\d{1,2}/\d{1,2}|" clock "|now|today|date|time)"
        s := Trim(StrReplace(StrReplace(expr, "：", ":"), "／", "/"))
        s := StrReplace(StrReplace(s, "＋", "+"), "－", "-")
        if (s = "")
            return []
        if (liveKey = "")
            liveKey := expr

        ; 纯数字算式可用 = 强制按数学计算。两个普通分数相减仍然是算术。
        if RegExMatch(s, "[()*^%]") || (explicitCalc && !RegExMatch(s, "i)[:a-z]"))
            return []
        if RegExMatch(s, "i)^(" literal ")(?:\s*([+-])\s*(.*))?$", &parts) {
            left := parts[1], op := parts[2], right := parts[3]
            if (op != "" && RegExMatch(right, "i)^" literal "$")) {
                if RegExMatch(left, shortDate) && RegExMatch(right, shortDate)
                    return []
                if (op = "+")
                    return this.DateTimeError("两个日期或时刻只能相减，加法请使用 +1d、+2h 等偏移量")
                return this.TimeDifference(left, right, now, liveKey)
            }

            ; 分数、常数和十六进制等普通算式仍交给计算器。
            if (op = "" && RegExMatch(left, shortDate))
                || (RegExMatch(left, "^[\d/-]+$") && RegExMatch(right, "i)^(?:pi|e|0x)"))
                return []
            if (op != "" && RegExMatch(left, shortDate) && !RegExMatch(right, "i)^(?:\d+(?:\.\d+)?)?\s*[ywdhms]"))
                return []
            base := this.ParseDateTimeLiteral(left, now, true)
            if !IsObject(base)
                return this.DateTimeError()
            key := base.isNow || !RegExMatch(left, "^\d{4}[-/]") ? liveKey : ""
            label := base.isNow ? "" : base.label
            offset := op = "" ? (base.kind = "date" ? "0d" : "0s") : op right
            res := this.ApplyTimeOffset(offset, base.ts, base.kind, key, label)
            return res.Length ? res : this.DateTimeError("请在偏移量中指定单位，例如 +1d 2h30m")
        }

        ; 相对当前时间的混合加减，首段必须有单位。
        if RegExMatch(s, "i)^[+-]?\s*(?:\d+(?:\.\d+)?)?\s*[ywdhms]")
            return this.TimeOffset(s, now, liveKey)
        return []
    }

    static TimeOffset(expr, now := A_Now, liveKey := "") {
        return this.ApplyTimeOffset(expr, now, "", liveKey != "" ? liveKey : expr, "")
    }

    static ApplyTimeOffset(expr, baseNow, baseKind := "", liveKey := "", baseLabel := "") {
        try {
            parsed := this.ParseOffsetTokens(expr)
            if !IsObject(parsed)
                return []
            base := parsed.months ? this.AddMonths(baseNow, parsed.months) : baseNow
            if parsed.seconds < DateDiff("16010101000000", base, "Seconds")
                || parsed.seconds > DateDiff("99991231235959", base, "Seconds")
                throw ValueError()
            target := DateAdd(base, parsed.seconds, "Seconds")

            ; 相对偏移带日期单位时保留当前时分秒，显式纯日期则从零点起算。
            if (baseKind = "date")
                mode := parsed.hasTime ? "datetime" : "date"
            else
                mode := (baseKind = "datetime" || parsed.hasDate) ? "datetime" : "time"

            if (mode = "date") {
                day := FormatTime(target, "yyyy/MM/dd")
                desc := (baseLabel != "")
                    ? ("基准 " baseLabel "   ·   回车复制日期")
                    : (target = baseNow ? "今日日期（回车复制）" : "日期计算（回车复制）")
                item := {
                    icon: "📅", color: "0D9488", hotkey: "Date",
                    title: day, desc: desc,
                    needPrev: false, run: this.MakeCopyAction(day, "已复制日期")
                }
                if (liveKey != "")
                    item.liveTime := liveKey
                return [item]
            }

            if (mode = "datetime") {
                full := FormatTime(target, "yyyy-MM-dd HH:mm:ss")
                desc := (baseLabel != "")
                    ? ("基准 " baseLabel "   ·   回车复制日期时间")
                    : (baseKind = "date" ? "基准 " FormatTime(baseNow, "yyyy-MM-dd HH:mm:ss") "   ·   回车复制日期时间"
                        : target = baseNow ? "当前日期时间（回车复制）" : "当前 " FormatTime(baseNow, "yyyy-MM-dd HH:mm:ss") "   ·   回车复制日期时间")
                item := {
                    icon: "📅", color: "2563EB", hotkey: "DateTime",
                    title: full, desc: desc,
                    needPrev: false, run: this.MakeCopyAction(full, "已复制日期时间")
                }
                if (liveKey != "")
                    item.liveTime := liveKey
                return [item]
            }

            clock := FormatTime(target, "HH:mm:ss")
            crossDay := SubStr(target, 1, 8) != SubStr(baseNow, 1, 8)
            copyVal := (baseLabel != "" && crossDay) ? (FormatTime(target, "yyyy-MM-dd ") clock) : clock
            desc := (baseLabel != "")
                ? ("基准 " baseLabel "   ·   回车复制" (crossDay ? "日期时间" : "时间"))
                : (parsed.seconds = 0 ? "当前本地时间（回车复制）" : "本地时间 " FormatTime(baseNow, "HH:mm:ss") "   ·   回车只复制时间")
            item := {
                icon: "🕒", color: "2563EB", hotkey: "Time",
                title: crossDay ? FormatTime(target, "yyyy-MM-dd ") clock : clock,
                desc: desc,
                needPrev: false, run: this.MakeCopyAction(copyVal, "已复制时间")
            }
            if (liveKey != "")
                item.liveTime := liveKey
            return [item]
        } catch {
            return [{icon: "🕒", color: "EF4444", title: "时间超出范围", desc: "请缩小时间偏移量", hotkey: "Time"}]
        }
    }

    ; --- 时间戳工具 ---
    static ToolTimestamp(arg) {
        utcNow := A_NowUTC
        tzOff := Round(DateDiff(A_Now, utcNow, "Seconds") / 60) * 60
        if (arg = "") {
            sec := DateDiff(utcNow, "19700101000000", "Seconds")
            ms  := sec * 1000 + A_MSec
            nowStr := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
            return [
                { icon: "🕒", color: "2563EB", title: String(sec), desc: "当前 Unix 秒级时间戳 (回车复制)", hotkey: "10位",  needPrev: false, run: this.MakeCopyAction(String(sec), "已复制时间戳") },
                { icon: "🕒", color: "4F46E5", title: String(ms),  desc: "当前 Unix 毫秒时间戳 (回车复制)", hotkey: "13位",  needPrev: false, run: this.MakeCopyAction(String(ms), "已复制毫秒时间戳") },
                { icon: "📅", color: "0D9488", title: nowStr,      desc: "当前本地日期时间 (回车复制)",     hotkey: "Local", needPrev: false, run: this.MakeCopyAction(nowStr, "已复制时间") }
            ]
        }

        if RegExMatch(arg, "^-?\d{9,13}$") {
            num := Integer(arg)
            isMs := (StrLen(LTrim(arg, "-")) >= 12)
            sec  := isMs ? Floor(num / 1000) : num
            msRem := isMs ? num - sec * 1000 : 0
            localTs := DateAdd("19700101000000", sec + tzOff, "Seconds")
            utcTs   := DateAdd("19700101000000", sec, "Seconds")
            if (localTs = "" || utcTs = "")
                return this.DateTimeError("时间戳超出支持范围")
            suffix := isMs ? Format(".{:03d}", msRem) : ""
            localStr := FormatTime(localTs, "yyyy-MM-dd HH:mm:ss") suffix
            utcStr   := FormatTime(utcTs,   "yyyy-MM-dd HH:mm:ss") suffix " UTC"
            return [
                { icon: "📅", color: "0D9488", title: localStr, desc: "本地时间 (回车复制)", hotkey: "Local", needPrev: false, run: this.MakeCopyAction(localStr, "已复制本地时间") },
                { icon: "🌐", color: "2563EB", title: utcStr,   desc: "UTC 时间 (回车复制)", hotkey: "UTC",   needPrev: false, run: this.MakeCopyAction(utcStr, "已复制 UTC 时间") }
            ]
        }

        norm := StrReplace(StrReplace(arg, "／", "/"), "：", ":")
        if RegExMatch(norm, "^\d{4}[-/]\d{1,2}[-/]\d{1,2}(?:\s+\d{1,2}(?::\d{1,2}){0,2})?$") {
            if RegExMatch(norm, "\s+\d{1,2}$")
                norm .= ":00"
            parsed := this.ParseDateTimeLiteral(norm)
            if !IsObject(parsed)
                return this.DateTimeError()
            sec := DateDiff(parsed.ts, "19700101000000", "Seconds") - tzOff
            ms  := sec * 1000
            return [
                { icon: "🕒", color: "2563EB", title: String(sec), desc: "Unix 秒级时间戳 (回车复制)", hotkey: "10位", needPrev: false, run: this.MakeCopyAction(String(sec), "已复制时间戳") },
                { icon: "🕒", color: "4F46E5", title: String(ms),  desc: "Unix 毫秒时间戳 (回车复制)", hotkey: "13位", needPrev: false, run: this.MakeCopyAction(String(ms), "已复制毫秒时间戳") }
            ]
        }

        return [{ icon: "🕒", color: "64748B", title: "时间戳格式示例", desc: "ts / ts 1700000000 / ts 2026-12-13 21:00:00", hotkey: "TS", needPrev: false, run: () => "" }]
    }

    ; --- Base64 编解码 (UTF-8, 原生 crypt32) ---
    static ToolBase64(text, isDec, fromClip) {
        srcTag := fromClip ? " (来源: 剪贴板)" : ""
        if (text = "")
            return [{ icon: "64", color: "64748B", title: "无输入内容", desc: "请输入文本或先复制内容到剪贴板", hotkey: "B64", needPrev: false, run: () => "" }]
        try {
            out := isDec ? this.Base64Decode(text) : this.Base64Encode(text)
            label := isDec ? "Base64 解码" : "Base64 编码"
            return [{
                icon: "64", color: "7C3AED",
                title: StrLen(out) > 48 ? SubStr(out, 1, 48) "..." : out,
                desc:  label srcTag " — 回车复制完整结果",
                hotkey: isDec ? "B64D" : "B64",
                needPrev: false,
                run: this.MakeCopyAction(out, "已复制" label)
            }]
        } catch as e {
            return [{ icon: "64", color: "EF4444", title: "Base64 转换失败", desc: e.Message, hotkey: "B64", needPrev: false, run: () => "" }]
        }
    }

    static Base64Encode(str) {
        len := StrPut(str, "UTF-8") - 1
        if (len <= 0)
            return ""
        buf := Buffer(len, 0)
        StrPut(str, buf, len, "UTF-8")
        flags := 0x40000001
        chars := 0
        if !DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf, "UInt", len, "UInt", flags, "Ptr", 0, "UInt*", &chars)
            throw Error("编码失败")
        out := Buffer(chars * 2, 0)
        DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf, "UInt", len, "UInt", flags, "Ptr", out, "UInt*", &chars)
        return StrGet(out, "UTF-16")
    }

    static Base64Decode(b64) {
        s := RegExReplace(b64, "\s+", "")
        if (s = "")
            return ""
        bytes := 0
        if !DllCall("crypt32\CryptStringToBinaryW", "WStr", s, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &bytes, "Ptr", 0, "Ptr", 0)
            throw Error("不是合法的 Base64 字符串")
        buf := Buffer(bytes + 1, 0)
        DllCall("crypt32\CryptStringToBinaryW", "WStr", s, "UInt", 0, "UInt", 1, "Ptr", buf, "UInt*", &bytes, "Ptr", 0, "Ptr", 0)
        return StrGet(buf, bytes, "UTF-8")
    }

    ; --- URL 编解码 (UTF-8) ---
    static ToolUrl(text, isDec, fromClip) {
        srcTag := fromClip ? " (来源: 剪贴板)" : ""
        if (text = "")
            return [{ icon: "%", color: "64748B", title: "无输入内容", desc: "请输入文本或先复制内容到剪贴板", hotkey: "URL", needPrev: false, run: () => "" }]
        out := isDec ? this.UrlDecode(text) : this.UrlEncode(text)
        label := isDec ? "URL 解码" : "URL 编码"
        return [{
            icon: "%", color: "0284C7",
            title: StrLen(out) > 48 ? SubStr(out, 1, 48) "..." : out,
            desc:  label srcTag " — 回车复制完整结果",
            hotkey: isDec ? "URLD" : "URL",
            needPrev: false,
            run: this.MakeCopyAction(out, "已复制" label)
        }]
    }

    static UrlEncode(str) {
        len := StrPut(str, "UTF-8") - 1
        if (len <= 0)
            return ""
        buf := Buffer(len, 0)
        StrPut(str, buf, len, "UTF-8")
        out := ""
        loop len {
            b := NumGet(buf, A_Index - 1, "UChar")
            if ((b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
             || b = 45 || b = 46 || b = 95 || b = 126)
                out .= Chr(b)
            else
                out .= Format("%{:02X}", b)
        }
        return out
    }

    static UrlDecode(str) {
        s := StrReplace(str, "+", " ")
        bytes := []
        i := 1, n := StrLen(s)
        while (i <= n) {
            ch := SubStr(s, i, 1)
            if (ch = "%" && i + 2 <= n && RegExMatch(SubStr(s, i + 1, 2), "^[0-9A-Fa-f]{2}$")) {
                bytes.Push(Integer("0x" SubStr(s, i + 1, 2)))
                i += 3
            } else {
                bLen := StrPut(ch, "UTF-8") - 1
                tmp := Buffer(bLen, 0)
                StrPut(ch, tmp, bLen, "UTF-8")
                loop bLen
                    bytes.Push(NumGet(tmp, A_Index - 1, "UChar"))
                i++
            }
        }
        if (bytes.Length = 0)
            return ""
        out := Buffer(bytes.Length + 1, 0)
        for idx, b in bytes
            NumPut("UChar", b, out, idx - 1)
        return StrGet(out, bytes.Length, "UTF-8")
    }

    ; ==========================================================================
    ; 纯 AHK v2 递归下降数学表达式求值器
    ; ==========================================================================
    static EvalMath(expr) {
        try {
            toks := this.MathTokenize(expr)
            if (toks.Length = 0)
                return { ok: false, val: 0, err: "空表达式" }
            st := { toks: toks, pos: 1 }
            val := this.MathParseAdd(st)
            if (st.pos <= toks.Length)
                return { ok: false, val: 0, err: "多余字符: " toks[st.pos].v }
            return { ok: true, val: val, err: "" }
        } catch as e {
            return { ok: false, val: 0, err: e.Message }
        }
    }

    static MathTokenize(s) {
        toks := []
        i := 1, n := StrLen(s)
        while (i <= n) {
            rest := SubStr(s, i)
            if RegExMatch(rest, "^\s+", &m) {
                i += StrLen(m[0])
            } else if RegExMatch(rest, "^0[xX][0-9A-Fa-f]+", &m) {
                toks.Push({ t: "num", v: Integer(m[0]) })
                i += StrLen(m[0])
            } else if RegExMatch(rest, "^\d+(?:\.\d+)?", &m) {
                toks.Push({ t: "num", v: Number(m[0]) })
                i += StrLen(m[0])
            } else if RegExMatch(rest, "^[A-Za-z_][A-Za-z0-9_]*", &m) {
                toks.Push({ t: "id", v: StrLower(m[0]) })
                i += StrLen(m[0])
            } else if RegExMatch(rest, "^(\*\*|//)", &m) {
                toks.Push({ t: "op", v: m[1] })
                i += 2
            } else if InStr("+-*/%^(),", SubStr(rest, 1, 1)) {
                toks.Push({ t: "op", v: SubStr(rest, 1, 1) })
                i++
            } else {
                throw Error("非法字符: " SubStr(rest, 1, 1))
            }
        }
        return toks
    }

    static MathPeek(st) {
        return (st.pos <= st.toks.Length) ? st.toks[st.pos] : ""
    }

    static MathParseAdd(st) {
        v := this.MathParseMul(st)
        while (tk := this.MathPeek(st)) && tk.t = "op" && (tk.v = "+" || tk.v = "-") {
            st.pos++
            r := this.MathParseMul(st)
            v := (tk.v = "+") ? (v + r) : (v - r)
        }
        return v
    }

    static MathParseMul(st) {
        v := this.MathParsePow(st)
        while (tk := this.MathPeek(st)) && tk.t = "op" && (tk.v = "*" || tk.v = "/" || tk.v = "//" || tk.v = "%") {
            st.pos++
            r := this.MathParsePow(st)
            if ((tk.v = "/" || tk.v = "//" || tk.v = "%") && r = 0)
                throw Error("除数不能为 0")
            if (tk.v = "*")
                v := v * r
            else if (tk.v = "/")
                v := v / r
            else if (tk.v = "//")
                v := Floor(v / r)
            else
                v := Mod(v, r)
        }
        return v
    }

    static MathParsePow(st) {
        v := this.MathParseUnary(st)
        if (tk := this.MathPeek(st)) && tk.t = "op" && (tk.v = "**" || tk.v = "^") {
            st.pos++
            r := this.MathParsePow(st)
            v := v ** r
        }
        return v
    }

    static MathParseUnary(st) {
        if (tk := this.MathPeek(st)) && tk.t = "op" && (tk.v = "+" || tk.v = "-") {
            st.pos++
            r := this.MathParseUnary(st)
            return (tk.v = "-") ? -r : r
        }
        return this.MathParsePrimary(st)
    }

    static MathParsePrimary(st) {
        tk := this.MathPeek(st)
        if !tk
            throw Error("表达式不完整")
        if (tk.t = "num") {
            st.pos++
            return tk.v
        }
        if (tk.t = "op" && tk.v = "(") {
            st.pos++
            v := this.MathParseAdd(st)
            endTk := this.MathPeek(st)
            if (!endTk || endTk.t != "op" || endTk.v != ")")
                throw Error("缺少右括号")
            st.pos++
            return v
        }
        if (tk.t = "id") {
            name := tk.v
            st.pos++
            if (name = "pi")
                return 3.141592653589793
            if (name = "e")
                return 2.718281828459045
            nx := this.MathPeek(st)
            if (!nx || nx.t != "op" || nx.v != "(")
                throw Error("未知标识符: " name)
            st.pos++
            args := []
            if !(this.MathPeek(st) && this.MathPeek(st).v = ")") {
                loop {
                    args.Push(this.MathParseAdd(st))
                    sep := this.MathPeek(st)
                    if (sep && sep.t = "op" && sep.v = ",")
                        st.pos++
                    else
                        break
                }
            }
            endTk := this.MathPeek(st)
            if (!endTk || endTk.t != "op" || endTk.v != ")")
                throw Error("函数缺少右括号")
            st.pos++
            return this.MathCall(name, args)
        }
        throw Error("意外符号: " tk.v)
    }

    static MathCall(name, args) {
        if (args.Length < 1)
            throw Error("函数缺少参数: " name)
        switch name {
            case "sqrt":  return Sqrt(args[1])
            case "abs":   return Abs(args[1])
            case "round": return args.Length >= 2 ? Round(args[1], Integer(args[2])) : Round(args[1])
            case "floor": return Floor(args[1])
            case "ceil":  return Ceil(args[1])
            case "sin":   return Sin(args[1])
            case "cos":   return Cos(args[1])
            case "tan":   return Tan(args[1])
            case "ln":    return Ln(args[1])
            case "log":   return Log(args[1])
            case "min":   return Min(args*)
            case "max":   return Max(args*)
        }
        throw Error("不支持的函数: " name)
    }

    static FormatNumber(v) {
        if (v = Floor(v) && Abs(v) < 1e15)
            return String(Integer(v))
        s := Format("{:.8f}", v)
        s := RegExReplace(s, "0+$", "")
        s := RegExReplace(s, "\.$", "")
        return s
    }

    ; ==========================================================================
    ; 模糊搜索打分
    ; ==========================================================================
    static FuzzyScore(query, haystack) {
        h := StrLower(haystack)
        words := StrSplit(RegExReplace(Trim(StrLower(query)), "\s+", " "), " ")
        total := 0
        for w in words {
            if (w = "")
                continue
            pos := InStr(h, w)
            if (pos > 0) {
                total += 100 + (pos = 1 ? 30 : 0)
                continue
            }
            qi := 1, qLen := StrLen(w), hPos := 1, matched := 0
            while (qi <= qLen) {
                ch := SubStr(w, qi, 1)
                found := InStr(h, ch, , hPos)
                if !found
                    return 0
                hPos := found + 1
                matched++
                qi++
            }
            total += 20 + matched * 2
        }
        return total
    }

    static SortScored(arr) {
        n := arr.Length
        loop n - 1 {
            i := A_Index + 1
            cur := arr[i]
            j := i - 1
            while (j >= 1 && arr[j].score < cur.score) {
                arr[j + 1] := arr[j]
                j--
            }
            arr[j + 1] := cur
        }
    }
}
