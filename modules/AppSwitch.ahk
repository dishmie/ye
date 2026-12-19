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
            Features.Bind("AppSwitch.Switch" key, "$#" key, this.Handler(key))
    }

    static Handler(key) {
        return (*) => this.Switch(key)
    }

    static Switch(key) {
        ; Indicator 未启用时 Mode 取不到, 退回 life
        mode := Config.Modules["Indicator"] ? Indicator.Mode : "life"

        if !Config.Apps.Has(mode) || !Config.Apps[mode].Has(key)
            return
        app := Config.Apps[mode][key]
        ToggleOrRun(app.win, app.run)
    }
}
