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
        "Palette",       true, ; 个人命令面板 (大写键+Space)
        "Basic",         true  ; 零散基础热键 (滚轮/撤销/Hugo/网络修复等)
    )

    ; --- 指示灯 ---
    static Indicator := {
        size:       30,          ; 主灯直径(px), 扇形半径随之变化
        alpha:      225,         ; 0-255, 越小越透明
        animMs:     220,         ; 切换模式时的颜色过渡时长(ms), 设 1 即近似无动画
        colorLife:  "39C5BB",    ; 苍绿 (初音色)
        colorWork:  "FF6B35",    ; 琥珀橙
        iconLife:   "",          ; 可选: Life 模式自定义 .ico/.png (留空则显示扇形主灯)
        iconWork:   "",          ; 可选: Work 模式自定义 .ico/.png (留空则显示扇形主灯)
        badgeSize:  22,          ; 状态徽章尺寸(px)
        badgeGap:   5,           ; 状态徽章间距(px)
        syncMs:     3000,        ; 同步硬件麦克风静音 & 任务栏定位的间隔(ms), 0=关闭
        ; 状态徽章配置:
        ;   icon  - 自定义 .ico / .png 路径 (留空或文件不存在时自动显示 emoji)
        ;   emoji - 默认显示的 emoji / 符号
        ;   color - 徽章边框 / emoji 着色 / OSD 主题色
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
        autoOnModeSwitch:       true,  ; 切换 Life/Work 时, 若存在同名布局则自动恢复
        minimizeOthersOnSwitch: true   ; 恢复布局时自动最小化无关窗口 (一键清场)
    }

    ; --- 导航/鼠标/窗口 ---
    static Nav := {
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
    static Paths := {
        trayIcon:  "d:\yangbalu\ico\eden\ye.ico",
        fixWifi:   "D:\yangbalu\cao\shell\fix_wifi.bat",
        hugoBlog:  "D:\emacs-30.1\Org\blog"
    }
}
