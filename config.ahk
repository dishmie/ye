; ==============================================================================
; config.ahk - 模块开关与全局配置
;
; 改这里就能启用/禁用模块, 不用动任何逻辑代码。
; 改完重新加载脚本 (托盘右键 -> Reload Script, 或 Ctrl+Alt+R)。
; ==============================================================================

class Config {
    ; --- 模块开关 ---
    ; false = 该模块完全不加载, 其热键不会注册
    static Modules := Map(
        "Indicator",  true,    ; 右下角模式指示灯 (Life/Work)
        "Nav",        true,    ; F13 导航块 (hjkl 移动 / Alt 选中 / 鼠标宏)
        "AppSwitch",  true,    ; Win+2/3 按模式切换程序
        "Sms",        true,    ; 短信验证码监听 (依赖 adb)
        "RegexGen",   true,    ; 正则生成器 GUI
        "PortCheck",     true, ; 端口占用查询 GUI (Alt+Shift+P)
        "ShutdownTimer", true, ; 定时关机/重启 GUI (大写键+F4)
        "SnipOcr",       true, ; 框选贴图 & 离线 OCR (大写键+F1 / O)
        "Layout",        true, ; 工作区窗口布局快照 & 快速分屏
        "Palette",       true, ; 个人命令面板 (大写键+Alt+Space)
        "Basic",         true  ; 零散基础热键 (滚轮/撤销/Hugo/网络修复等)
    )

    ; --- 指示灯 ---
    static Indicator := {
        size:       84,          ; 主图标尺寸(px)，过场随之缩放
        alpha:      250,         ; 0-255, 越小越透明
        animMs:     3200,        ; 模式过场时长(ms)，设 0 关闭所有状态动画
        colorLife:  "39C5BB",    ; 苍绿 (初音色)
        colorWork:  "FF6B35",    ; 琥珀橙
        iconLife:   "",          ; 可选: .ico/.png 替换椰子树
        iconWork:   "",          ; 可选: .ico/.png 替换打字小猫
        badgeSize:  46,          ; 右侧竖排状态徽章尺寸(px)
        badgeGap:   6,           ; 状态徽章间距(px)
        syncMs:     3000,        ; 同步硬件麦克风静音 & 任务栏定位的间隔(ms), 0=关闭
        ; 状态徽章配置:
        ;   icon  - 自定义 .ico / .png 路径 (留空显示内置动画图标)
        ;   emoji - 文字提示中的符号
        ;   color - 徽章与 OSD 主题色
        badges: Map(
            "mic",      { icon: "", emoji: "🔇", color: "FF4D4F" },  ; 麦克风静音
            "awake",    { icon: "", emoji: "☕", color: "FFD166" },  ; 防休眠开启
            "shutdown", { icon: "", emoji: "⏰", color: "A78BFA" },  ; 定时关机进行中
            "sms",      { icon: "", emoji: "💬", color: "38BDF8" }   ; 短信监听开启
        )
    }

    ; --- 现代 GDI+ 浮层提示 / 进度条 (替代原生 ToolTip) ---
    static Osd := {
        enabled:      true,      ; false = 退回原生 ToolTip
        scale:        1.35,      ; 文字提示与进度条的整体缩放
        alpha:        238,       ; 浮层不透明度 (0-255)
        fadeMs:       160,       ; 消失淡出时长(ms)
        bottomOffset: 88         ; 距离任务栏上沿的高度(px)
    }

    ; --- 程序切换 (Win+2 / Win+3) ---
    ; work / life 两套映射, 由指示灯模块的当前模式决定用哪套
    static Apps := Map(
        "work", Map(
            "2", { win: "ahk_exe Code.exe",      run: A_Desktop "\Code.lnk" },
            "3", { win: "ahk_exe idea64.exe",    run: A_Desktop "\idea.lnk" }
        ),
        "life", Map(
            "2", { win: "ahk_exe EmEditor.exe",  run: A_Desktop "\EmEditor.lnk" },
            "3", { win: "ahk_exe emacs.exe",     run: A_Desktop "\emacs.lnk" }
        )
    )

    ; --- 短信监听 ---
    static Sms := {
        interval: 3000    ; 轮询间隔(ms)
    }

    ; --- 窗口布局快照 ---
    static Layout := {
        autoOnModeSwitch:       true,  ; 自动恢复同名布局的初始值，菜单设置优先
        minimizeOthersOnSwitch: true,  ; 恢复布局时自动最小化无关窗口 (一键清场)
        openMissingApps: true,
        launchTimeoutMs: 8000,         ; 所有缺失程序共用一次等待
        ; 可选：手动覆盖少数特殊程序的启动入口（普通程序与商店/MSIX 应用默认自动识别）。
        programs: Map(),
        ; 仅作默认初始值；各台电脑的实际脚本目录/文件在布局管理「终端脚本…」里配置（存本机 features.ini）。
        terminalScriptDirs: [],
        ; 手动绑定优先于自动扫描（可覆盖，设为 "" 可屏蔽对应标题）。
        terminalScripts: Map()
    }

    ; --- 导航/鼠标/窗口 ---
    static Nav := {
        tapMs:          200,   ; 大写键单独按下后在此时间内松开才切换大小写(ms)
        clickInterval:  50,    ; v 连点默认间隔(ms)
        clickEscape:    50,    ; 鼠标移动超过此距离(px)则停止连点
        doubleTapMs:    300,   ; gg 判定为双击的时间窗(ms)
        alphaStep:      15,    ; 滚轮调节窗口透明度的步进 (0-255)
        minAlpha:       55,    ; 窗口最低不透明度 (防止完全看不见)
        brightnessStep: 5,     ; ;/' 调节屏幕亮度的步进 (%)
        volumeStep:     5,     ; [/] 调节系统音量的步进 (%)
        killConfirmMs:  1500   ; x 强杀窗口双击确认时间窗(ms)
    }

    ; --- 热键速率告警 ---
    ; AHK 默认 70 次 / 2000ms 就弹告警。滚轮倾斜类鼠标会连续发大量事件
    ; (实测入站 ~38 事件/秒), 每个都命中滚轮热键, 正常操作就会撞到阈值。
    ; 放宽到 500/2000 —— 真正的 Send 死循环是每秒上万次, 这个量级仍拦得住。
    ; 想彻底关掉弹窗: interval 设为 0。
    static HotkeyRate := {
        interval:       2000,   ; 统计窗口(ms), 0 = 完全关闭告警弹窗
        maxPerInterval: 500     ; 窗口内允许的热键激活次数上限
    }

    ; --- 路径 ---
    ; 优先读取本机 features.ini 的 [Paths] 段（不进 Git），此处留空作为回退。
    static Paths := {
        xpipe:     "",  ; 留空自动查找，也可在 features.ini [Paths] 指定 xpipe
        wt:        "",  ; 留空自动查找，也可在 features.ini [Paths] 指定 wt
        trayIcon:  "",  ; 本机托盘图标路径（features.ini [Paths] trayIcon）
        fixWifi:   "",  ; 本机网络修复脚本（features.ini [Paths] fixWifi）
        hugoBlog:  ""   ; 本机 Hugo 博客目录（features.ini [Paths] hugoBlog）
    }

    static Path(name) {
        ini := A_ScriptDir "\features.ini"
        val := FileExist(ini) ? Trim(IniRead(ini, "Paths", name, ""), ' "') : ""
        if val != ""
            return val
        return this.Paths.HasOwnProp(name) ? this.Paths.%name% : ""
    }
}
