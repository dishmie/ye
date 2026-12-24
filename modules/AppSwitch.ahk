; ==============================================================================
; modules/AppSwitch.ahk - 按当前模式切换程序
;
; 映射表在 config.ahk 的 Config.Apps, 增删程序不用动这里。
; 依赖 Indicator 模块提供当前模式; Indicator 未启用时固定用 life 组。
;
; 热键:
;   Win+2 / Win+3   切换/启动对应程序
; ==============================================================================

class AppSwitch {
    static Start() {
        for key, _ in Config.Apps["life"]
            Features.Bind("AppSwitch.Switch" key, "$#" key, this.Handler(key), this.Condition(key))
    }

    static Handler(key) {
        return (*) => this.Switch(key)
    }

    ; 条件不满足时让 Windows 原生处理 Win+数字。
    static Condition(key) {
        return (*) => this.Available(key)
    }

    static Available(key) {
        app := this.CurrentApp(key)
        if !app
            return false
        if WinExist(app.win)
            return true
        target := app.run
        if !target || !FileExist(target)
            return false
        if RegExMatch(target, "i)\.lnk$") {
            try FileGetShortcut(app.run, &target)
            catch
                return false
        }
        return target != "" && FileExist(target) && !DirExist(target)
    }

    static CurrentApp(key) {
        ; Indicator 未启用时 Mode 取不到, 退回 life
        mode := Config.Modules["Indicator"] ? Indicator.Mode : "life"

        return Config.Apps.Has(mode) ? Config.Apps[mode].Get(key, false) : false
    }

    static Switch(key) {
        app := this.CurrentApp(key)
        if app
            ToggleOrRun(app.win, app.run)
    }
}
