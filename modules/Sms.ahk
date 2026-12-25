; ==============================================================================
; modules/Sms.ahk - 短信验证码监听 (依赖 adb)
;
; 轮询手机短信收件箱, 识别到验证码自动复制到剪贴板。
;
; 热键:
;   Ctrl+Alt+F9    手动抓一次
;   大写键(F13)+F9  开/关自动监听
; ==============================================================================

class Sms {
    static listening := false
    static lastSms   := ""
    static timer     := ""      ; 必须存起来: SetTimer 靠函数对象身份识别定时器,
                                ; 每次现写一个箭头函数都是新对象, 关不掉旧的

    static Start() {
        this.timer := () => Sms.Fetch(false)
        Features.Bind("Sms.Fetch", "^!F9", (*) => this.Fetch(true))
        Features.Bind("Sms.Listen", "F9", (*) => this.Toggle(), (*) => Nav.capsDown)
    }

    static Toggle() {
        this.listening := !this.listening
        Indicator.SetStatus("sms", this.listening)
        if (this.listening) {
            ShowTip(Indicator.BadgeEmoji("sms") " 短信监听已开启，监控中...", 2000, Indicator.BadgeColor("sms"))
            SetTimer this.timer, Config.Sms.interval
        } else {
            SetTimer this.timer, 0
            ShowTip("短信监听已关闭", 1500, "94A3B8")
        }
    }

    static Fetch(isManual) {
        tmp := A_Temp "\sms_res.txt"
        q   := Chr(39)    ; 单引号, 供内层 PowerShell 包裹路径

        cmd := 'powershell -WindowStyle Hidden -Command "adb shell content query'
             . ' --uri content://sms/inbox --projection body'
             . ' | Select-Object -First 1 > ' q tmp q '"'
        RunWait cmd, , "Hide"

        if !FileExist(tmp)
            return

        body := FileRead(tmp)
        FileDelete tmp

        ; 自动模式下内容没变就不打扰
        if (!isManual && body == this.lastSms)
            return

        code := ""
        if RegExMatch(body, "\b\d{6}\b", &m)
            code := m[0]
        else if RegExMatch(body, "i)(验证码|码|code|验证).*?(\d{4,5})", &m)
            code := m[2]

        if (code != "") {
            A_Clipboard   := code
            this.lastSms  := body
            ShowTip("验证码已复制: " code, 3000)
        } else if (isManual) {
            ShowTip("获取失败: 未能识别验证码")
        }
    }
}
