; ==============================================================================
; lib/Gdip.ahk - 最小化 GDI+ 封装
;
; 只包含画一个抗锯齿扇形所需的部分, 不是完整的 Gdip_All.ahk。
; 需要更多绘图能力时再按需扩充, 或换成社区完整库。
;
; 用法:
;   Gdip.Startup()                          进程启动时调用一次
;   layered := Gdip.CreateLayered(w, h)     拿到一块 32 位透明画布
;   Gdip.FillPie(layered, argb, ...)        往上画
;   Gdip.PushToWindow(hwnd, layered, x, y)  推到分层窗口
;   Gdip.FreeLayered(layered)               释放
; ==============================================================================

class Gdip {
    static token := 0

    static Startup() {
        if this.token
            return
        if !DllCall("LoadLibrary", "Str", "gdiplus", "Ptr")
            throw Error("无法加载 gdiplus.dll")

        ; GdiplusStartupInput: {UInt32 版本=1, Ptr 回调=0, BOOL=0, BOOL=0}
        si := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
        NumPut("UInt", 1, si, 0)
        if DllCall("gdiplus\GdiplusStartup", "Ptr*", &token := 0, "Ptr", si, "Ptr", 0)
            throw Error("GdiplusStartup 失败")
        this.token := token

        OnExit((*) => Gdip.Shutdown())
    }

    static Shutdown() {
        if !this.token
            return
        DllCall("gdiplus\GdiplusShutdown", "Ptr", this.token)
        this.token := 0
    }

    ; 建一块 32 位 per-pixel alpha 的画布。
    ;
    ; 注意: 不能用 GdipCreateFromHDC 拿 Graphics —— 那条路经 GDI 渲染, 会丢掉
    ; alpha 通道, 画完 DIB 里全是 0, UpdateLayeredWindow 推上去就是全透明(看不见)。
    ; 正确做法是用 GdipCreateBitmapFromScan0 让 GDI+ 位图直接包住 DIB 内存,
    ; 再从该位图取 Graphics, 这样 alpha 才会真正写进去。
    static CreateLayered(w, h) {
        hdc := DllCall("CreateCompatibleDC", "Ptr", 0, "Ptr")

        ; BITMAPINFOHEADER: 负高度 = 自上而下, 32bpp
        bi := Buffer(40, 0)
        NumPut("UInt", 40, bi, 0)
        NumPut("Int",   w, bi, 4)
        NumPut("Int",  -h, bi, 8)
        NumPut("UShort", 1,  bi, 12)
        NumPut("UShort", 32, bi, 14)
        NumPut("UInt",   0,  bi, 16)      ; BI_RGB

        hbm := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0
                     , "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
        obm := DllCall("SelectObject", "Ptr", hdc, "Ptr", hbm, "Ptr")

        ; 0x26200A = PixelFormat32bppARGB
        DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", w, "Int", h
              , "Int", w * 4, "Int", 0x26200A, "Ptr", bits, "Ptr*", &pBmp := 0)
        DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", pBmp, "Ptr*", &g := 0)
        ; 4 = SmoothingModeAntiAlias
        DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", g, "Int", 4)

        return { hdc: hdc, hbm: hbm, obm: obm, g: g, pBmp: pBmp, w: w, h: h }
    }

    static FreeLayered(L) {
        DllCall("gdiplus\GdipDeleteGraphics", "Ptr", L.g)
        DllCall("gdiplus\GdipDisposeImage",   "Ptr", L.pBmp)
        DllCall("SelectObject", "Ptr", L.hdc, "Ptr", L.obm)
        DllCall("DeleteObject", "Ptr", L.hbm)
        DllCall("DeleteDC",     "Ptr", L.hdc)
    }

    static Clear(L, argb := 0x00000000) {
        DllCall("gdiplus\GdipGraphicsClear", "Ptr", L.g, "UInt", argb)
    }

    ; 填充扇形。argb 形如 0xAARRGGBB; 角度以 3 点钟方向为 0, 顺时针为正。
    ; x/y/w/h 是弧所在椭圆的外接矩形, 不是扇形本身的包围盒。
    static FillPie(L, argb, x, y, w, h, startAngle, sweepAngle) {
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &brush := 0)
        DllCall("gdiplus\GdipFillPie", "Ptr", L.g, "Ptr", brush
              , "Float", x, "Float", y, "Float", w, "Float", h
              , "Float", startAngle, "Float", sweepAngle)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
    }

    ; 把画布推给分层窗口 (WS_EX_LAYERED), alpha 为整体不透明度 0-255
    static PushToWindow(hwnd, L, x, y, alpha := 255) {
        pt   := Buffer(8, 0), NumPut("Int", x, pt, 0), NumPut("Int", y, pt, 4)
        sz   := Buffer(8, 0), NumPut("Int", L.w, sz, 0), NumPut("Int", L.h, sz, 4)
        src  := Buffer(8, 0)    ; 源点 (0,0)

        ; BLENDFUNCTION: {AC_SRC_OVER=0, 0, alpha, AC_SRC_ALPHA=1}
        bf := Buffer(4, 0)
        NumPut("UChar", 0,     bf, 0)
        NumPut("UChar", 0,     bf, 1)
        NumPut("UChar", alpha, bf, 2)
        NumPut("UChar", 1,     bf, 3)

        DllCall("UpdateLayeredWindow", "Ptr", hwnd, "Ptr", 0
              , "Ptr", pt, "Ptr", sz, "Ptr", L.hdc, "Ptr", src
              , "UInt", 0, "Ptr", bf, "UInt", 2)    ; 2 = ULW_ALPHA
    }

    ; "39C5BB" -> 0xFF39C5BB
    static Argb(hex, alpha := 255) {
        return (alpha << 24) | Integer("0x" hex)
    }
}
