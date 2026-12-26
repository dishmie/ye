#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; 仅加载面板，不启动主脚本、注册热键或读写用户设置。
#Warn VarUnset, Off
#Include ..\modules\Palette.ahk

class TestPalette extends Palette {
    static copied := ""
    static offsetTimer := () => TestPalette.TickOffset()
    static CopyVal(val, label) => this.copied := val
    static BuildCommandPool() => []
    static HasLiveShutdownItem() => false
    static Paint() => 0
    static Close(*) => SetTimer(this.offsetTimer, 0)

    static EvalInlineTools(raw, now := "20261226103635") {
        ; 刷新还在处理 4h4 时输入最后一个字符，复现丢失 Change 的时序。
        if (raw = "4h4" && IsObject(this.edSearch) && this.edSearch.Value = raw) {
            PostMessage(0x102, Ord("8"), 1, this.edSearch.Hwnd)
            Sleep 40
        }
        return super.EvalInlineTools(raw, now)
    }
}

checks := 0
Check(ok, label) {
    global checks
    checks++
    if !ok
        throw Error(label)
}

Expect(expr, expected, now := "20261226103635", copy := unset) {
    rows := TestPalette.EvalInlineTools(expr, now)
    actual := rows.Length ? rows[1].title : ""
    Check(actual == expected, expr " -> " actual " (expected " expected ")")
    if !rows.Length
        return
    if (expected = "日期或时间无效" || expected = "时间超出范围") {
        Check(!rows[1].HasOwnProp("run"), expr " should not be executable")
        return
    }
    TestPalette.copied := ""
    rows[1].run.Call()
    Check(TestPalette.copied == (copy ?? expected), expr " copied " TestPalette.copied)
}

TestEdits() {
    p := TestPalette
    p.gui := Gui()
    p.edSearch := p.gui.AddEdit()
    p.edSearch.Value := "4h"
    p.edSearch.OnEvent("Change", (*) => p.Refresh(false))
    SendMessage(0xB1, 2, 2, p.edSearch.Hwnd)
    PostMessage(0x102, Ord("4"), 1, p.edSearch.Hwnd)
    loop 50 {
        Sleep 10
        if (p.items.Length && p.items[1].liveTime = "4h48")
            break
    }
    Check(p.edSearch.Value = "4h48" && p.items[1].title = "15:24:35", "rapid edit")
    p.edSearch.Value := "4h50"
    p.TickOffset()
    Check(p.items[1].title = "15:26:35", "stale timer")
    p.edSearch.Value := "4h48"
    p.copied := ""
    p.RunSelected()
    Check(p.copied = "15:24:35", "stale Enter")
    p.edSearch.Value := "1h"
    p.RunSelected(true)
    Check(p.copied = "15:24:35", "double click must not run a replacement row")
    p.Close()
    p.gui.Destroy()
}

try {
    Expect("4h48", "15:24:35")
    Expect("4h50", "15:26:27", "20261226103627")
    loop 60 {
        n := A_Index - 1
        for sign in [-1, 1] {
            q := (sign = -1 ? "-" : "") "4h" Format("{:02d}", n)
            Check(Palette.ParseOffsetTokens(q).seconds = sign * (14400 + n * 60), q)
        }
    }
    Expect("date", "2026/12/26")
    Expect("today", "2026/12/26")
    Expect("time", "10:36:35")
    Expect("now", "2026-12-26 10:36:35")
    Expect("today+2h", "2026-12-26 02:00:00")
    Expect("now - today", "10小时 36分 35秒")
    Expect("date - 2026-12-26", "0秒")
    Expect("1d-30m", "2026-12-27 10:06:35")
    Expect("-1h5min", "09:31:35")
    Expect("-1h+5m20", "09:41:55")
    Expect("1h30 15", "12:06:50")
    Expect("1hour 30MINUTES 15sec", "12:06:50")
    Expect("1y 2mo 3w 4d 5h 6m 7s", "2028-03-22 15:42:42")
    Expect("1w1", "2027-01-03 10:36:35")
    Expect("2h＋1d", "2026-12-27 12:36:35")
    Expect("1s", "2027-01-01 00:00:00", "20261231235959", "00:00:00")
    Expect("23:30+1h", "2026-12-27 00:30:00")
    Expect("2024-01-31 + 1mo", "2024/02/29")
    Expect("2024-01-31 + 1mo1mo", "2024/03/31")
    Expect("2024-02-29 12:34:56 + 1y", "2025-02-28 12:34:56")
    Expect("2000-03-31 - 1mo", "2000/02/29")
    Expect("1900-03-31 - 1mo", "1900/02/28")
    Expect("2026/01/31+0.5mo0.5mo", "2026/02/28")
    Expect("2026-01-01-0.5d", "2025-12-31 12:00:00")
    Expect("0.5s0.5s", "10:36:36")
    Expect("-0.4s0.4s", "10:36:34")
    Expect("1.4s-0.9s", "10:36:36")
    Expect("1.4s-0.91s", "10:36:35")
    Expect("2024/01/31 23:45:30+1mo15m", "2024-03-01 00:00:30")
    Expect("date+1d", "2026/12/27")
    Expect("2026-12-31+2027-01-01", "日期或时间无效")
    Expect("18：30－09：15", "9小时 15分")
    Expect("=18:30-09:15", "9小时 15分")
    Expect("2024-03-01 - 2/29", "1天")
    Expect("2/29 - 2024/03/01", "-1天")
    Expect("08:00 - 2024-02-28 09:00", "-1小时")
    Expect("2024-02-28 09:00 - 08:00", "1小时")
    Expect("2024-03-01 00:00:00 - 2024-02-28 23:59:59", "1天 1秒")
    Expect("2026-12-27 - now", "13小时 23分 25秒")
    Expect("9999-12-31 23:59:59+1s", "时间超出范围")
    Expect("1601-01-01-1s", "时间超出范围")
    Expect("18446744073709551616h", "时间超出范围")
    for q in ["2026-02-29 - 2026-02-28", "2024-02-29 - 2023-02-29", "2026/13/01+1d",
              "24:00+1s", "12:60-01:00", "12:00:60", "ts 2026-02-29", "ts -99999999999"]
        Expect(q, "日期或时间无效")
    Check(Palette.ToolTimestamp("-100000000001")[2].title = "1966-10-31 14:13:19.999 UTC", "negative ms")
    for q in ["sms", "shutdown", "1h++2m", "1h--2m", "1h+-3", "1s2", "1h30.5.2"]
        Expect(q, "")
    Expect("1/2-1/3", "0.16666667")
    Expect("1000/2-3", "497")
    Expect("2026-10/5", "2024")
    Expect("1/2+pi", "3.64159265")
    Expect("4/2+0xA", "12")
    Expect("1/2+sqrt(4)", "2.5")
    Expect("=2024-01-02-2024-01-01", "-5")
    TestEdits()
    FileAppend("PASS " checks " checks`n", "*")
} catch as e {
    FileAppend("FAIL " e.Message "`n" e.Stack "`n", "**", "UTF-8")
    ExitApp 1
}
ExitApp 0
