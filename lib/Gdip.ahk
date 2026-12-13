; ==============================================================================
; lib/Gdip.ahk - 轻量级 GDI+ 封装
;
; 面向分层窗口 (WS_EX_LAYERED + UpdateLayeredWindow) 的 32 位预乘 Alpha 绘图,
; 支撑右下角状态灯 (Indicator) 与现代浮层提示/进度条 (Osd)。
;
; 用法:
;   Gdip.Startup()                          进程启动时调用一次
;   layered := Gdip.CreateLayered(w, h)     拿到一块 32 位预乘 Alpha 透明画布
;   Gdip.FillPie / FillEllipse / FillRoundRect / DrawText ...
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

    ; 建一块 32 位 per-pixel premultiplied alpha (PARGB) 画布。
    ;
    ; 注意:
    ; 1. 不能用 GdipCreateFromHDC 拿 Graphics —— 那条路经 GDI 渲染, 会丢掉 alpha。
    ;    必须用 GdipCreateBitmapFromScan0 让 GDI+ 位图直接包住 DIB 内存。
    ; 2. UpdateLayeredWindow (AC_SRC_ALPHA) 要求预乘 Alpha: 用 0xE200B (PARGB)
    ;    替代 0x26200A (ARGB), 半透明背景与抗锯齿边缘才不会出现黑/白镶边。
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

        ; 0xE200B = PixelFormat32bppPARGB
        DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", w, "Int", h
              , "Int", w * 4, "Int", 0xE200B, "Ptr", bits, "Ptr*", &pBmp := 0)
        DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", pBmp, "Ptr*", &g := 0)
        ; 4 = SmoothingModeAntiAlias, 4 = TextRenderingHintAntiAlias (兼容透明层)
        DllCall("gdiplus\GdipSetSmoothingMode",      "Ptr", g, "Int", 4)
        DllCall("gdiplus\GdipSetPixelOffsetMode",    "Ptr", g, "Int", 4)
        DllCall("gdiplus\GdipSetInterpolationMode",  "Ptr", g, "Int", 7)
        DllCall("gdiplus\GdipSetTextRenderingHint",  "Ptr", g, "Int", 4)

        return { hdc: hdc, hbm: hbm, obm: obm, g: g, pBmp: pBmp, w: w, h: h }
    }

    ; 加载 .ico / .png / .jpg / .bmp 为 GDI+ Bitmap。
    ; .ico 走 LoadImageW 指定目标像素尺寸, 确保多分辨率图标选中最清晰的那一帧。
    static LoadIconBitmap(path, size := 24) {
        if (path = "" || !FileExist(path))
            return 0
        SplitPath path, , , &ext
        pBmp := 0
        if (StrLower(ext) = "ico") {
            ; IMAGE_ICON=1, LR_LOADFROMFILE=0x10
            hIcon := DllCall("user32\LoadImageW", "Ptr", 0, "WStr", path
                           , "UInt", 1, "Int", size, "Int", size, "UInt", 0x10, "Ptr")
            if !hIcon
                return 0
            hr := DllCall("gdiplus\GdipCreateBitmapFromHICON", "Ptr", hIcon, "Ptr*", &pBmp)
            DllCall("user32\DestroyIcon", "Ptr", hIcon)
            return (hr = 0) ? pBmp : 0
        }
        hr := DllCall("gdiplus\GdipCreateBitmapFromFile", "WStr", path, "Ptr*", &pBmp)
        return (hr = 0) ? pBmp : 0
    }

    static DrawImage(L, pBmp, x, y, w, h) {
        if !pBmp
            return
        DllCall("gdiplus\GdipDrawImageRect", "Ptr", L.g, "Ptr", pBmp
              , "Float", x, "Float", y, "Float", w, "Float", h)
    }

    static DisposeImage(pBmp) {
        if pBmp
            DllCall("gdiplus\GdipDisposeImage", "Ptr", pBmp)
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

    static FillEllipse(L, argb, x, y, w, h) {
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &brush := 0)
        DllCall("gdiplus\GdipFillEllipse", "Ptr", L.g, "Ptr", brush
              , "Float", x, "Float", y, "Float", w, "Float", h)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
    }

    static DrawEllipse(L, argb, penW, x, y, w, h) {
        DllCall("gdiplus\GdipCreatePen1", "UInt", argb, "Float", penW, "Int", 2, "Ptr*", &pen := 0)
        DllCall("gdiplus\GdipDrawEllipse", "Ptr", L.g, "Ptr", pen
              , "Float", x, "Float", y, "Float", w, "Float", h)
        DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
    }

    static DrawLine(L, argb, penW, x1, y1, x2, y2) {
        DllCall("gdiplus\GdipCreatePen1", "UInt", argb, "Float", penW, "Int", 2, "Ptr*", &pen := 0)
        ; LineCapRound = 2
        DllCall("gdiplus\GdipSetPenStartCap", "Ptr", pen, "Int", 2)
        DllCall("gdiplus\GdipSetPenEndCap",   "Ptr", pen, "Int", 2)
        DllCall("gdiplus\GdipDrawLine", "Ptr", L.g, "Ptr", pen
              , "Float", x1, "Float", y1, "Float", x2, "Float", y2)
        DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
    }

    static FillRoundRect(L, argb, x, y, w, h, r) {
        if (w <= 0 || h <= 0)
            return
        path := this.CreateRoundRectPath(x, y, w, h, r)
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &brush := 0)
        DllCall("gdiplus\GdipFillPath", "Ptr", L.g, "Ptr", brush, "Ptr", path)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
        DllCall("gdiplus\GdipDeletePath",  "Ptr", path)
    }

    static DrawRoundRect(L, argb, penW, x, y, w, h, r) {
        if (w <= 0 || h <= 0)
            return
        path := this.CreateRoundRectPath(x, y, w, h, r)
        DllCall("gdiplus\GdipCreatePen1", "UInt", argb, "Float", penW, "Int", 2, "Ptr*", &pen := 0)
        DllCall("gdiplus\GdipDrawPath", "Ptr", L.g, "Ptr", pen, "Ptr", path)
        DllCall("gdiplus\GdipDeletePen",  "Ptr", pen)
        DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    }

    static CreateRoundRectPath(x, y, w, h, r) {
        r := Min(r, w / 2, h / 2)
        d := r * 2
        DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path := 0)
        if (r <= 0.5) {
            DllCall("gdiplus\GdipAddPathRectangle", "Ptr", path
                  , "Float", x, "Float", y, "Float", w, "Float", h)
            return path
        }
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x,         "Float", y,         "Float", d, "Float", d, "Float", 180, "Float", 90)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y,         "Float", d, "Float", d, "Float", 270, "Float", 90)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y + h - d, "Float", d, "Float", d, "Float", 0,   "Float", 90)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x,         "Float", y + h - d, "Float", d, "Float", d, "Float", 90,  "Float", 90)
        DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
        return path
    }

    ; 测量文字宽高 (px)。style: 0=常规, 1=粗体
    static MeasureText(L, text, fontName := "Microsoft YaHei", fontPx := 14, style := 0, maxW := 0) {
        if !this.CreateFontPair(fontName, fontPx, style, &family, &font)
            return { w: StrLen(text) * fontPx, h: fontPx + 6 }
        DllCall("gdiplus\GdipCreateStringFormat", "Int", 0, "UShort", 0, "Ptr*", &fmt := 0)
        layoutRect := Buffer(16, 0)
        NumPut("Float", maxW, layoutRect, 8)
        NumPut("Float", maxW > 0 ? 400.0 : 0.0, layoutRect, 12)
        bound := Buffer(16, 0)
        DllCall("gdiplus\GdipMeasureString", "Ptr", L.g, "WStr", text, "Int", -1
              , "Ptr", font, "Ptr", layoutRect, "Ptr", fmt, "Ptr", bound, "Ptr", 0, "Ptr", 0)
        DllCall("gdiplus\GdipDeleteStringFormat", "Ptr", fmt)
        DllCall("gdiplus\GdipDeleteFont",         "Ptr", font)
        DllCall("gdiplus\GdipDeleteFontFamily",   "Ptr", family)
        return { w: NumGet(bound, 8, "Float"), h: NumGet(bound, 12, "Float") }
    }

    ; 绘制文字。align: 0=左, 1=中, 2=右; vAlign: 0=上, 1=中, 2=下
    static DrawText(L, text, argb, x, y, w, h
                  , fontName := "Microsoft YaHei", fontPx := 14, style := 0, align := 0, vAlign := 1) {
        if !this.CreateFontPair(fontName, fontPx, style, &family, &font)
            return
        DllCall("gdiplus\GdipCreateStringFormat", "Int", 0, "UShort", 0, "Ptr*", &fmt := 0)
        DllCall("gdiplus\GdipSetStringFormatAlign",     "Ptr", fmt, "Int", align)
        DllCall("gdiplus\GdipSetStringFormatLineAlign", "Ptr", fmt, "Int", vAlign)
        DllCall("gdiplus\GdipSetStringFormatTrimming",  "Ptr", fmt, "Int", 3) ; 3 = EllipsisCharacter
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &brush := 0)
        rect := Buffer(16, 0)
        NumPut("Float", x, rect, 0), NumPut("Float", y, rect, 4)
        NumPut("Float", w, rect, 8), NumPut("Float", h, rect, 12)
        DllCall("gdiplus\GdipDrawString", "Ptr", L.g, "WStr", text, "Int", -1
              , "Ptr", font, "Ptr", rect, "Ptr", fmt, "Ptr", brush)
        DllCall("gdiplus\GdipDeleteBrush",        "Ptr", brush)
        DllCall("gdiplus\GdipDeleteStringFormat", "Ptr", fmt)
        DllCall("gdiplus\GdipDeleteFont",         "Ptr", font)
        DllCall("gdiplus\GdipDeleteFontFamily",   "Ptr", family)
    }

    static CreateFontPair(fontName, fontPx, style, &family, &font) {
        family := 0, font := 0
        if DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", fontName, "Ptr", 0, "Ptr*", &family) {
            if DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", "Segoe UI", "Ptr", 0, "Ptr*", &family)
                return false
        }
        ; UnitPixel = 2
        if DllCall("gdiplus\GdipCreateFont", "Ptr", family, "Float", fontPx, "Int", style, "Int", 2, "Ptr*", &font) {
            DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", family)
            family := 0
            return false
        }
        return true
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
