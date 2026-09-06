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
        "Basic",      true     ; 零散基础热键 (滚轮/撤销/Hugo/网络修复等)
    )

    ; --- 指示灯 ---
    static Indicator := {
        size:       30,          ; 直径(px), 扇形半径随之变化
        alpha:      200,         ; 0-255, 越小越透明
        animMs:     220,         ; 切换模式时的颜色过渡时长(ms), 设 1 即近似无动画
        colorLife:  "39C5BB",    ; 苍绿 (初音色)
        colorWork:  "FF6B35"     ; 琥珀橙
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

    ; --- 导航/鼠标 ---
    static Nav := {
        clickInterval: 50,     ; v 连点默认间隔(ms)
        clickEscape:   50,     ; 鼠标移动超过此距离(px)则停止连点
        doubleTapMs:   300     ; gg 判定为双击的时间窗(ms)
    }

    ; --- 路径 ---
    static Paths := {
        trayIcon:  "d:\yangbalu\ico\eden\ye.ico",
        fixWifi:   "D:\yangbalu\cao\shell\fix_wifi.bat",
        hugoBlog:  "D:\emacs-30.1\Org\blog"
    }
}
