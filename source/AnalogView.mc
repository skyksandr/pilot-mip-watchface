using Toybox.WatchUi;
using Toybox.Graphics;
using Toybox.System;
using Toybox.Lang;
using Toybox.Math;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.Weather;
using Toybox.Application;
using Toybox.ActivityMonitor;
using Toybox.SensorHistory;
using Toybox.Activity;
using Toybox.Complications;
using Toybox.Position;

class AnalogView extends WatchUi.WatchFace {

    private var _cx as Lang.Number = 0;
    private var _cy as Lang.Number = 0;
    private var _radius as Lang.Number = 0;
    private var _width as Lang.Number = 0;
    private var _height as Lang.Number = 0;

    private var _lastSecBbox as Lang.Array or Null = null;
    private var _offscreen as Graphics.BufferedBitmap or Null = null;
    private var _lastRenderedMin as Lang.Number = -1;
    private var _stepsIcon as WatchUi.BitmapResource or Null = null;
    private var _weekdayFont as Graphics.VectorFont or Null = null;

    private var _awake as Lang.Boolean = true;
    private var _partialUpdatesAllowed as Lang.Boolean = true;
    // Watch heading in HEADING_STEP units, null when asleep or unknown.
    private var _headingStep as Lang.Number or Null = null;
    private var _sunLocation as Position.Location or Null = null;
    private var _sunCacheKey as Lang.Number = -1;
    private var _sunriseHour as Lang.Float = 0.0;
    private var _sunsetHour as Lang.Float = 0.0;
    private var _nextSunriseHour as Lang.Float = 0.0;

    private const SECOND_LEN_RATIO = 0.88;
    private const SECOND_TAIL = 22;
    private const PIVOT_R = 11;
    private const PIVOT_INNER_R = 4;
    private const HAND_COLOR = 0xFFFFFF;
    private const HAND_BASE_INSET = 4;
    private const CUTOUT_GAP = 5;
    private const TICK_OUTER_INSET = 0;
    private const TICK_TRACK_WIDTH = 10;
    private const MINUTE_TICK_LEN = 5;
    private const MINUTE_TICK_COLOR = 0xAAAAAA;
    private const NIGHT_BG_COLOR = 0x000000;
    private const ALT_MARKER_COLOR = 0xFF8800;
    private const ALT_MARKER_BASE_R = 114;
    private const STEPS_ARC_R = 100;
    private const STEPS_NUM_DASHES = 11;
    private const STEPS_DASH_RATIO = 0.65;
    private const STEPS_PEN_DONE = 6;
    private const STEPS_PEN_TODO = 4;
    private const STEPS_COLOR_DONE = 0xFF4444;
    private const STEPS_COLOR_TODO = 0x550000;
    private const INACTIVE_TEXT_COLOR = 0x555555;
    // Seven-segment sizes: [digit width, digit height (even), stroke, gap].
    private const SEG_LARGE = [16, 30, 4, 3];
    private const SEG_SMALL = [7, 14, 2, 2];
    // Lit segments per digit 0-9, bits 0..6 = a..g (top, upper right, lower
    // right, bottom, lower left, upper left, middle).
    private const SEG_DIGITS = [0x3F, 0x06, 0x5B, 0x4F, 0x66, 0x6D, 0x7D, 0x07, 0x7F, 0x6F];
    private const SUN_ARC_R = 102;
    private const SUN_ARC_PEN = 4;
    private const SUN_ACTIVE_SHARE = 0.7;
    private const SUN_MARKER_HALF = 6;
    private const SUN_ARC_START = 228.75;
    private const SUN_ARC_SPAN = 55.0;
    private const SUN_ARC_GAP = 3.0;
    private const SUN_DAY_COLOR = 0xFFAA00;
    private const SUN_NIGHT_COLOR = 0x5555FF;
    private const SUN_UNKNOWN_COLOR = 0x555555;
    private const BB_ARC_START = 76.25;
    // 20% per segment from the bottom up, red (drained) to yellow (fresh).
    // Segments above the level use the dim set.
    private const BB_COLORS = [0xFF0000, 0xFF5500, 0xFFAA00, 0xFFFF00, 0xFFFF55];
    private const BB_DIM_COLORS = [0x550000, 0x550000, 0x555500, 0x555500, 0x555500];
    private const RING_COLOR = 0xAA0000;
    private const UV_MAX = 11;
    private const ARROW_W = 14;
    private const UNIT_COLOR = 0xAAAAAA;
    private const ROW_PRESSURE_Y = 43;
    private const ROW_WIND_Y = 64;
    private const HEADING_STEP = 10;
    private const WIND_RELATIVE_COLOR = 0x00AAFF;
    private const ARROW_COLOR = 0xAAAAAA;
    private const TREND_WINDOW_SEC = 10800;
    // Share of the air pressure lost per meter of climb, standard atmosphere at 15 °C.
    private const PRESSURE_LOSS_PER_M = 0.0001186;

    function initialize() {
        WatchFace.initialize();
    }

    function onLayout(dc as Graphics.Dc) as Void {
        _width = dc.getWidth();
        _height = dc.getHeight();
        _cx = _width / 2;
        _cy = _height / 2;
        _radius = (_cx < _cy ? _cx : _cy);

        var ref = Graphics.createBufferedBitmap({
            :width => _width,
            :height => _height
        });
        if (ref != null) {
            _offscreen = ref.get();
        }

        _stepsIcon = WatchUi.loadResource(Rez.Drawables.StepsIcon);

        _weekdayFont = loadVectorFontOrNull("RobotoCondensedRegular", 22);
    }

    private function loadVectorFontOrNull(face as Lang.String, size as Lang.Number) as Graphics.VectorFont or Null {
        try {
            return Graphics.getVectorFont({:face => face, :size => size});
        } catch (e) {
            return null;
        }
    }

    // Returning from the on-device settings menu lands here.
    function onShow() as Void {
        invalidateBuffer();
    }

    function onHide() as Void {}

    function invalidateBuffer() as Void {
        _lastRenderedMin = -1;
    }

    function onEnterSleep() as Void {
        _awake = false;
        _lastSecBbox = null;
        WatchUi.requestUpdate();
    }

    function onExitSleep() as Void {
        _awake = true;
        _lastSecBbox = null;
        WatchUi.requestUpdate();
    }

    // Without partial updates a second hand drawn asleep would stay frozen for a minute.
    function stopPartialUpdates() as Void {
        _partialUpdatesAllowed = false;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var clockTime = System.getClockTime();
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);

        dc.clearClip();

        if (_offscreen != null) {
            var headingStep = readHeadingStep();
            if (_lastRenderedMin != clockTime.min || _headingStep != headingStep) {
                _headingStep = headingStep;
                renderFace(_offscreen.getDc(), clockTime, info);
                _lastRenderedMin = clockTime.min;
            }
            dc.drawBitmap(0, 0, _offscreen);
        } else {
            renderFace(dc, clockTime, info);
        }

        if (_awake || _partialUpdatesAllowed) {
            drawSecond(dc, clockTime.sec);
            _lastSecBbox = secondHandBbox(clockTime.sec);
        }
        drawCenterCap(dc);
    }

    // Asleep the face redraws once a minute, so a heading would go stale: null.
    private function readHeadingStep() as Lang.Number or Null {
        if (!_awake) { return null; }
        var info = Activity.getActivityInfo();
        if (info == null || info.currentHeading == null) { return null; }
        var deg = wrapDeg((info.currentHeading * 180.0 / Math.PI).toFloat());
        return Math.round(deg / HEADING_STEP).toNumber() % (360 / HEADING_STEP);
    }

    function onPartialUpdate(dc as Graphics.Dc) as Void {
        if (_offscreen == null) {
            return;
        }
        var clockTime = System.getClockTime();
        var sec = clockTime.sec;

        var newBbox = secondHandBbox(sec);
        var clip = (_lastSecBbox != null) ? unionRect(_lastSecBbox, newBbox) : newBbox;
        clip = clampRect(clip);

        dc.setClip(clip[0], clip[1], clip[2], clip[3]);
        dc.drawBitmap(0, 0, _offscreen);
        drawSecond(dc, sec);
        drawCenterCap(dc);
        dc.clearClip();
        _lastSecBbox = newBbox;
    }

    private function renderFace(dc as Graphics.Dc, clockTime, info as Gregorian.Info) as Void {
        drawDayNightBackground(dc);
        drawTicks(dc, info);
        drawSteps(dc);
        drawWeekdays(dc, info);
        drawWeather(dc);
        drawIndicators(dc);
        drawSunIndicator(dc, clockTime);
        drawBodyBatteryArc(dc);
        drawPressure(dc);
        drawWind(dc);
        drawDigitalTime(dc, clockTime);

        var hourFloat = (clockTime.hour % 12) + clockTime.min / 60.0;
        var hourAngle = hourFloat / 12.0 * 2.0 * Math.PI;
        var minuteAngle = clockTime.min / 60.0 * 2.0 * Math.PI;

        drawHand(dc, hourAngle, _radius * 0.60, 14);
        drawHand(dc, minuteAngle, _radius * 0.84, 10);

        drawAltTimezone(dc, clockTime);
    }

    private function drawSecond(dc as Graphics.Dc, sec as Lang.Number) as Void {
        var angle = (sec / 60.0) * 2.0 * Math.PI;
        var s = Math.sin(angle);
        var c = Math.cos(angle);
        var length = _radius * SECOND_LEN_RATIO;
        var tail = SECOND_TAIL.toFloat();

        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(
            _cx - s * tail,
            _cy + c * tail,
            _cx + s * length,
            _cy - c * length
        );
        dc.setPenWidth(1);
    }

    private function drawCenterCap(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, PIVOT_R);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx, _cy, PIVOT_INNER_R);
    }

    private function secondHandBbox(sec as Lang.Number) as Lang.Array {
        var angle = (sec / 60.0) * 2.0 * Math.PI;
        var s = Math.sin(angle);
        var c = Math.cos(angle);
        var length = _radius * SECOND_LEN_RATIO;
        var tail = SECOND_TAIL.toFloat();

        var x1 = _cx + s * length;
        var y1 = _cy - c * length;
        var x2 = _cx - s * tail;
        var y2 = _cy + c * tail;

        var pad = 6;
        var minx = (x1 < x2 ? x1 : x2) - pad;
        var maxx = (x1 > x2 ? x1 : x2) + pad;
        var miny = (y1 < y2 ? y1 : y2) - pad;
        var maxy = (y1 > y2 ? y1 : y2) + pad;

        return [
            minx.toNumber(),
            miny.toNumber(),
            (maxx - minx).toNumber(),
            (maxy - miny).toNumber()
        ];
    }

    private function unionRect(a as Lang.Array, b as Lang.Array) as Lang.Array {
        var ax2 = a[0] + a[2];
        var ay2 = a[1] + a[3];
        var bx2 = b[0] + b[2];
        var by2 = b[1] + b[3];
        var x = a[0] < b[0] ? a[0] : b[0];
        var y = a[1] < b[1] ? a[1] : b[1];
        var x2 = ax2 > bx2 ? ax2 : bx2;
        var y2 = ay2 > by2 ? ay2 : by2;
        return [x, y, x2 - x, y2 - y];
    }

    private function clampRect(r as Lang.Array) as Lang.Array {
        var x = r[0];
        var y = r[1];
        var w = r[2];
        var h = r[3];
        if (x < 0) { w += x; x = 0; }
        if (y < 0) { h += y; y = 0; }
        if (x + w > _width) { w = _width - x; }
        if (y + h > _height) { h = _height - y; }
        if (w < 1) { w = 1; }
        if (h < 1) { h = 1; }
        return [x, y, w, h];
    }

    private function drawDayNightBackground(dc as Graphics.Dc) as Void {
        dc.setColor(NIGHT_BG_COLOR, NIGHT_BG_COLOR);
        dc.clear();
    }

    private function drawDiagonalText(
        dc as Graphics.Dc,
        cx as Lang.Number,
        cy as Lang.Number,
        font as Graphics.FontType,
        text as Lang.String,
        topColor as Lang.Number,
        bottomColor as Lang.Number
    ) as Void {
        var w = dc.getTextWidthInPixels(text, font);
        var h = dc.getFontHeight(font);
        var x0 = cx - w / 2;
        var y0 = cy - h / 2;

        dc.clearClip();
        dc.setColor(bottomColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy, font, text,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var tanA = Math.tan(30.0 * Math.PI / 180.0);
        dc.setColor(topColor, Graphics.COLOR_TRANSPARENT);
        for (var r = 0; r < h; r++) {
            var xEndRel = (w / 2.0 + (h / 2.0 - r) / tanA).toNumber();
            if (xEndRel <= 0) {
                break;
            }
            if (xEndRel > w) {
                xEndRel = w;
            }
            dc.setClip(x0, y0 + r, xEndRel, 1);
            dc.drawText(cx, cy, font, text,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        dc.clearClip();
    }

    private function drawAltTimezone(dc as Graphics.Dc, clockTime) as Void {
        if (!getEnabledProp()) {
            return;
        }
        var altOffsetUtcMin = getOffsetProp();
        var localOffsetUtcMin = clockTime.timeZoneOffset / 60;
        var altOffsetHours = (altOffsetUtcMin - localOffsetUtcMin) / 60.0;

        var localHourFloat = clockTime.hour + clockTime.min / 60.0;
        var altHourFloat = localHourFloat + altOffsetHours;
        while (altHourFloat < 0.0) { altHourFloat += 12.0; }
        while (altHourFloat >= 12.0) { altHourFloat -= 12.0; }

        var altAngle = altHourFloat / 12.0 * 2.0 * Math.PI;
        var s = Math.sin(altAngle);
        var c = Math.cos(altAngle);

        // Triangle on the rim pointing outward; the black one behind separates it
        // from the ticks and digits it passes over.
        dc.setAntiAlias(true);
        dc.setColor(NIGHT_BG_COLOR, Graphics.COLOR_TRANSPARENT);
        fillHandPoly(dc, s, c, [[ALT_MARKER_BASE_R - 2, -9.0], [_radius + 4, 0.0], [ALT_MARKER_BASE_R - 2, 9.0]]);
        dc.setColor(ALT_MARKER_COLOR, Graphics.COLOR_TRANSPARENT);
        fillHandPoly(dc, s, c, [[ALT_MARKER_BASE_R, -6.0], [_radius, 0.0], [ALT_MARKER_BASE_R, 6.0]]);
        dc.setAntiAlias(false);
    }

    private function drawSteps(dc as Graphics.Dc) as Void {
        var info = ActivityMonitor.getInfo();
        if (info == null) {
            return;
        }
        var steps = (info.steps != null) ? info.steps : 0;
        var goal = (info.stepGoal != null && info.stepGoal > 0) ? info.stepGoal : 10000;

        var progress = steps.toFloat() / goal.toFloat();
        if (progress > 1.0) { progress = 1.0; }

        var startClockDeg = 51.0 * 6.0;
        var totalSpanDeg = 18.0 * 6.0;
        var pitch = totalSpanDeg / STEPS_NUM_DASHES;
        var dashDeg = pitch * STEPS_DASH_RATIO;
        var doneCount = (progress * STEPS_NUM_DASHES).toNumber();

        for (var i = 0; i < STEPS_NUM_DASHES; i++) {
            var dashStartClock = startClockDeg + i * pitch;
            var dashEndClock = dashStartClock + dashDeg;
            var startMath = wrapDeg(90.0 - dashStartClock);
            var endMath = wrapDeg(90.0 - dashEndClock);

            var done = i < doneCount;
            dc.setPenWidth(done ? STEPS_PEN_DONE : STEPS_PEN_TODO);
            dc.setColor(
                done ? STEPS_COLOR_DONE : STEPS_COLOR_TODO,
                Graphics.COLOR_TRANSPARENT
            );
            dc.drawArc(_cx, _cy, STEPS_ARC_R, Graphics.ARC_CLOCKWISE, startMath, endMath);
        }
        dc.setPenWidth(1);

        var valueK = steps / 1000.0;
        var valueStr = valueK.format("%.1f") + "k";

        var iconW = (_stepsIcon != null) ? _stepsIcon.getWidth() : 0;
        var iconH = (_stepsIcon != null) ? _stepsIcon.getHeight() : 0;
        var gap = 4;
        var textW = dc.getTextWidthInPixels(valueStr, Graphics.FONT_XTINY);
        var totalW = iconW + gap + textW;
        var startX = _cx - totalW / 2;
        var centerY = _cy - 80;

        if (_stepsIcon != null) {
            dc.drawBitmap(startX, centerY - iconH / 2, _stepsIcon);
        }

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            startX + iconW + gap,
            centerY,
            Graphics.FONT_XTINY,
            valueStr,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function wrapDeg(d as Lang.Float) as Lang.Float {
        var r = d;
        while (r < 0.0) { r += 360.0; }
        while (r >= 360.0) { r -= 360.0; }
        return r;
    }

    private function drawTicks(dc as Graphics.Dc, info as Gregorian.Info) as Void {
        var rOuter = _radius - TICK_OUTER_INSET;
        var rInner = rOuter - TICK_TRACK_WIDTH;

        dc.setPenWidth(1);
        for (var m = 0; m < 60; m++) {
            // Hour marks are drawn below; 59/1 and 29/31 would touch the "12" and the date block.
            if (m % 5 == 0 || m == 59 || m == 1 || m == 29 || m == 31) { continue; }
            drawRadialTickFromBase(dc, m * 6.0, rOuter - MINUTE_TICK_LEN, MINUTE_TICK_LEN, MINUTE_TICK_COLOR);
        }

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);

        var rDigitVertical = 121;
        var rDigitHorizontal = 116;

        for (var i = 0; i < 12; i++) {
            var angle = (i.toFloat() / 12.0) * 2.0 * Math.PI;
            var s = Math.sin(angle);
            var c = Math.cos(angle);

            if (i == 0 || i == 3 || i == 6 || i == 9) {
                var rDigit = (i == 0 || i == 6) ? rDigitVertical : rDigitHorizontal;
                var xPos = (_cx + s * rDigit).toNumber();
                var yPos = (_cy - c * rDigit).toNumber();
                var label;
                if (i == 6) {
                    label = info.day.format("%02d");
                    drawDateBlock(dc, 180.0, 18.0, 110, 130);
                } else if (i == 0) {
                    label = "12";
                } else {
                    label = i.toString();
                }
                drawDiagonalText(
                    dc,
                    xPos,
                    yPos,
                    Graphics.FONT_TINY,
                    label,
                    0xFFAA00,
                    0xFF5500
                );
                dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            } else {
                dc.drawLine(
                    _cx + s * rInner,
                    _cy - c * rInner,
                    _cx + s * rOuter,
                    _cy - c * rOuter
                );
            }
        }
    }

    private function drawIndicators(dc as Graphics.Dc) as Void {
        var hr = getHeartRate();
        var stress = getStressLevel();
        var uv = getUvIndex();

        var leftCx = _cx - 52;
        var rightCx = _cx + 52;
        var indR = 27;

        var indCy = _cy + 8;

        drawIndicatorBackground(dc, leftCx, indCy, indR);
        drawIndicatorBackground(dc, rightCx, indCy, indR);

        drawRingIndicator(dc, leftCx, indCy, indR, stress, RING_COLOR);
        drawRingIndicator(dc, rightCx, indCy, indR, (uv != null) ? uv * 100 / UV_MAX : null, uvColor(uv));

        drawHeartIcon(dc, leftCx, indCy - 8);
        if (hr != null && hr > 0) {
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                leftCx, indCy + 8,
                Graphics.FONT_XTINY,
                hr.toString(),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        }

        dc.setColor(0xAAAAAA, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            rightCx, indCy - 8,
            Graphics.FONT_XTINY,
            "UV",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            rightCx, indCy + 8,
            Graphics.FONT_XTINY,
            (uv != null) ? uv.toString() : "--",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function drawHeartIcon(dc as Graphics.Dc, cx as Lang.Number, cy as Lang.Number) as Void {
        dc.setColor(0xAAAAAA, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(cx - 3, cy - 1, 3);
        dc.fillCircle(cx + 3, cy - 1, 3);
        dc.fillPolygon([
            [cx - 6, cy + 1],
            [cx + 6, cy + 1],
            [cx, cy + 6]
        ]);
    }

    private function getUvIndex() as Lang.Number or Null {
        var conditions = Weather.getCurrentConditions();
        if (conditions == null || !(conditions has :uvIndex) || conditions.uvIndex == null) {
            return null;
        }
        return Math.round(conditions.uvIndex).toNumber();
    }

    // WHO exposure categories: low, moderate, high, very high, extreme.
    private function uvColor(uv as Lang.Number or Null) as Lang.Number {
        if (uv == null || uv <= 2) { return 0x00AA00; }
        if (uv <= 5) { return 0xFFFF00; }
        if (uv <= 7) { return 0xFF5500; }
        if (uv <= 10) { return 0xFF0000; }
        return 0xAA00FF;
    }

    private function drawClockArc(
        dc as Graphics.Dc,
        radius as Lang.Number,
        startClockDeg as Lang.Float,
        endClockDeg as Lang.Float
    ) as Void {
        var startMath = wrapDeg(90.0 - startClockDeg);
        var endMath = wrapDeg(90.0 - endClockDeg);
        dc.drawArc(_cx, _cy, radius, Graphics.ARC_CLOCKWISE, startMath, endMath);
    }

    private function drawRadialTickFromBase(
        dc as Graphics.Dc,
        clockDeg as Lang.Float,
        baseRadius as Lang.Number,
        length as Lang.Number,
        color as Lang.Number
    ) as Void {
        var a = clockDeg * Math.PI / 180.0;
        var s = Math.sin(a);
        var c = Math.cos(a);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(
            _cx + s * baseRadius, _cy - c * baseRadius,
            _cx + s * (baseRadius + length), _cy - c * (baseRadius + length)
        );
    }

    // Midnight to midnight clockwise: night / day / night, with a white marker at
    // the current time. The zone we are in now is stretched to SUN_ACTIVE_SHARE
    // of the arc, so the scale is linear only within each zone.
    private function drawSunIndicator(dc as Graphics.Dc, clockTime as System.ClockTime) as Void {
        var nowHour = clockTime.hour + clockTime.min / 60.0;
        var arcEnd = SUN_ARC_START + SUN_ARC_SPAN;
        var markerDeg = SUN_ARC_START + SUN_ARC_SPAN * nowHour / 24.0;

        dc.setPenWidth(SUN_ARC_PEN);
        if (updateSunTimes(clockTime)) {
            // Sunset lands before sunrise when the watch timezone is far from the location's.
            var dayFirst = _sunsetHour < _sunriseHour;
            var first = dayFirst ? _sunsetHour : _sunriseHour;
            var second = dayFirst ? _sunriseHour : _sunsetHour;
            var outerColor = dayFirst ? SUN_DAY_COLOR : SUN_NIGHT_COLOR;
            var innerColor = dayFirst ? SUN_NIGHT_COLOR : SUN_DAY_COLOR;
            var half = SUN_ARC_GAP / 2.0;

            var inInner = nowHour >= first && nowHour < second;
            var innerSpan = SUN_ARC_SPAN * (inInner ? SUN_ACTIVE_SHARE : 1.0 - SUN_ACTIVE_SHARE);
            // Both outer pieces share one degrees-per-hour rate.
            var outerRate = (SUN_ARC_SPAN - innerSpan) / (24.0 - (second - first));
            var firstDeg = SUN_ARC_START + outerRate * first;
            var secondDeg = firstDeg + innerSpan;

            if (inInner) {
                markerDeg = firstDeg + innerSpan * (nowHour - first) / (second - first);
            } else if (nowHour < first) {
                markerDeg = SUN_ARC_START + outerRate * nowHour;
            } else {
                markerDeg = secondDeg + outerRate * (nowHour - second);
            }

            drawArcSegment(dc, SUN_ARC_START, firstDeg - half, outerColor);
            drawArcSegment(dc, firstDeg + half, secondDeg - half, innerColor);
            drawArcSegment(dc, secondDeg + half, arcEnd, outerColor);
            drawNextSunEvent(dc, nowHour);
        } else {
            drawArcSegment(dc, SUN_ARC_START, arcEnd, SUN_UNKNOWN_COLOR);
        }

        drawArcMarker(dc, markerDeg);
    }

    private function drawArcMarker(dc as Graphics.Dc, markerDeg as Lang.Float) as Void {
        dc.setPenWidth(7);
        drawRadialTickFromBase(dc, markerDeg, SUN_ARC_R - SUN_MARKER_HALF, 2 * SUN_MARKER_HALF, NIGHT_BG_COLOR);
        dc.setPenWidth(3);
        drawRadialTickFromBase(dc, markerDeg, SUN_ARC_R - SUN_MARKER_HALF, 2 * SUN_MARKER_HALF, Graphics.COLOR_WHITE);
        dc.setPenWidth(1);
    }

    private function drawBodyBatteryArc(dc as Graphics.Dc) as Void {
        var level = getBodyBatteryLevel();
        var n = BB_COLORS.size();
        var arcEnd = BB_ARC_START + SUN_ARC_SPAN;
        var pitch = (SUN_ARC_SPAN + SUN_ARC_GAP) / n;

        dc.setPenWidth(SUN_ARC_PEN);
        for (var i = 0; i < n; i++) {
            var segEnd = arcEnd - i * pitch;
            var color = SUN_UNKNOWN_COLOR;
            if (level != null) {
                color = (level > i * 100 / n) ? BB_COLORS[i] : BB_DIM_COLORS[i];
            }
            drawArcSegment(dc, segEnd - (pitch - SUN_ARC_GAP), segEnd, color);
        }
        dc.setPenWidth(1);
        if (level != null) {
            drawArcMarker(dc, arcEnd - SUN_ARC_SPAN * level / 100.0);
        }
    }

    // Aviation style: direction the wind blows from, speed in knots. The arrow
    // points where the wind is going: relative to the watch when the compass
    // heading is known, otherwise north-up in a different color.
    private function drawWind(dc as Graphics.Dc) as Void {
        var conditions = Weather.getCurrentConditions();
        if (conditions == null || conditions.windSpeed == null || conditions.windBearing == null) {
            return;
        }
        var knots = Math.round(conditions.windSpeed * 1.94384).toNumber();
        var bearing = conditions.windBearing % 360;
        var arrowDeg = (knots == 0) ? null : bearing + 180.0;
        var color = ARROW_COLOR;
        if (arrowDeg != null && _headingStep != null) {
            arrowDeg -= _headingStep * HEADING_STEP;
            color = WIND_RELATIVE_COLOR;
        }

        // North is reported as 360; 000 is reserved for calm.
        var dir = ((bearing == 0 && knots > 0) ? 360 : (knots == 0 ? 0 : bearing)).format("%03d");
        var speed = knots.toString();
        var unit = "kt";
        var degW = 6;
        var gap = 5;
        var unitGap = 3;
        var dirW = segmentTextWidth(dir, SEG_SMALL);
        var speedW = segmentTextWidth(speed, SEG_SMALL);
        var unitW = dc.getTextWidthInPixels(unit, Graphics.FONT_XTINY);
        var arrowW = (arrowDeg != null) ? ARROW_W : 0;
        var y = _cy + ROW_WIND_Y;
        var top = y - SEG_SMALL[1] / 2;
        var x = _cx - (arrowW + dirW + degW + gap + speedW + unitGap + unitW) / 2;

        if (arrowDeg != null) { drawArrow(dc, x + 5, y, arrowDeg, color); }
        x += arrowW;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        drawSegmentText(dc, x, top, dir, SEG_SMALL);
        x += dirW;
        dc.drawCircle(x + 3, top + 2, 2);
        x += degW + gap;
        drawSegmentText(dc, x, top, speed, SEG_SMALL);
        x += speedW + unitGap;
        dc.setColor(UNIT_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            x, y,
            Graphics.FONT_XTINY,
            unit,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function drawPressure(dc as Graphics.Dc) as Void {
        var qnh = getSeaLevelPressure();
        // QNH is always rounded down.
        var text = (qnh != null) ? (qnh / 100.0).toNumber().toString() : "----";

        var trend = (qnh != null) ? getPressureTrend() : null;
        var arrowDeg = null;
        if (trend != null) {
            arrowDeg = 90.0;
            if (trend >= 1.0) { arrowDeg = (trend >= 3.0) ? 0.0 : 45.0; }
            if (trend <= -1.0) { arrowDeg = (trend <= -3.0) ? 180.0 : 135.0; }
        }

        var arrowW = (arrowDeg != null) ? ARROW_W : 0;
        var x = _cx - (arrowW + segmentTextWidth(text, SEG_SMALL)) / 2;
        var y = _cy + ROW_PRESSURE_Y;
        if (arrowDeg != null) { drawArrow(dc, x + 5, y, arrowDeg, ARROW_COLOR); }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        drawSegmentText(dc, x + arrowW, y - SEG_SMALL[1] / 2, text, SEG_SMALL);
    }

    // In pascals.
    private function getSeaLevelPressure() as Lang.Numeric or Null {
        var info = Activity.getActivityInfo();
        if (info != null && isPlausibleQnh(info.meanSeaLevelPressure)) {
            return info.meanSeaLevelPressure;
        }
        try {
            var id = new Complications.Id(Complications.COMPLICATION_TYPE_SEA_LEVEL_PRESSURE);
            var value = Complications.getComplication(id).value;
            if (isPlausibleQnh(value)) { return value as Lang.Numeric; }
        } catch (e) {
            // The complication is not available on this firmware.
        }
        return null;
    }

    // World records are about 870 and 1085 hPa; an uncalibrated sensor can be far off.
    private function isPlausibleQnh(value) as Lang.Boolean {
        return (value instanceof Lang.Number || value instanceof Lang.Float)
            && value > 87000 && value < 109000;
    }

    // hPa change over about 3 hours. The history is measured at the watch, so
    // the effect of climbs and descents is taken out using the elevation
    // history. A change still too big for weather is not shown.
    private function getPressureTrend() as Lang.Float or Null {
        var newestFirst = {
            :period => new Time.Duration(TREND_WINDOW_SEC),
            :order => SensorHistory.ORDER_NEWEST_FIRST
        };
        var oldestFirst = {
            :period => new Time.Duration(TREND_WINDOW_SEC),
            :order => SensorHistory.ORDER_OLDEST_FIRST
        };
        var newest = firstValidEntry(SensorHistory.getPressureHistory(newestFirst));
        var oldest = firstValidEntry(SensorHistory.getPressureHistory(oldestFirst));
        if (newest == null || oldest == null) { return null; }
        if (newest.when.value() - oldest.when.value() < TREND_WINDOW_SEC / 2) { return null; }
        var delta = newest.data - oldest.data;

        var elevationNow = firstValidSample(SensorHistory.getElevationHistory(newestFirst));
        var elevationThen = firstValidSample(SensorHistory.getElevationHistory(oldestFirst));
        if (elevationNow != null && elevationThen != null) {
            var meanPressure = (newest.data + oldest.data) / 2.0;
            delta += (elevationNow - elevationThen) * meanPressure * PRESSURE_LOSS_PER_M;
        }

        delta /= 100.0;
        if (delta > 10.0 || delta < -10.0) { return null; }
        return delta;
    }

    // 0 degrees points up.
    private function drawArrow(
        dc as Graphics.Dc,
        ax as Lang.Number,
        y as Lang.Number,
        deg as Lang.Float,
        color as Lang.Number
    ) as Void {
        var a = deg * Math.PI / 180.0;
        var s = Math.sin(a);
        var c = Math.cos(a);
        dc.setAntiAlias(true);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(ax - s * 5, y + c * 5, ax + s * 2, y - c * 2);
        dc.fillPolygon([
            [ax + s * 6, y - c * 6],
            [ax + c * 4, y + s * 4],
            [ax - c * 4, y - s * 4]
        ]);
        dc.setPenWidth(1);
        dc.setAntiAlias(false);
    }

    private function drawArcSegment(
        dc as Graphics.Dc,
        startClockDeg as Lang.Float,
        endClockDeg as Lang.Float,
        color as Lang.Number
    ) as Void {
        // drawArc with start == end paints a full circle, so skip slivers.
        if (endClockDeg - startClockDeg < 1.0) { return; }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        drawClockArc(dc, SUN_ARC_R, startClockDeg, endClockDeg);
    }

    private function drawNextSunEvent(dc as Graphics.Dc, nowHour as Lang.Float) as Void {
        var toRise = _sunriseHour - nowHour;
        var toSet = _sunsetHour - nowHour;
        if (toRise <= 0.0) { toRise += 24.0; }
        if (toSet <= 0.0) { toSet += 24.0; }
        var isRise = toRise < toSet;
        var eventHour = _sunsetHour;
        if (isRise) {
            eventHour = (_sunriseHour > nowHour) ? _sunriseHour : _nextSunriseHour;
        }

        var totalMin = Math.round(eventHour * 60.0).toNumber() % 1440;
        var text = formatClock(totalMin / 60, totalMin % 60);

        var iconW = 15;
        var gap = 3;
        var textW = dc.getTextWidthInPixels(text, Graphics.FONT_XTINY);
        var x = _cx - 75 - (iconW + gap + textW) / 2;
        var y = _cy - 44;

        drawSunEventIcon(dc, x + textW + gap + iconW / 2, y + 5, isRise);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            x, y,
            Graphics.FONT_XTINY,
            text,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    // Half sun on the horizon with an arrow above: up for sunrise, down for sunset.
    private function drawSunEventIcon(
        dc as Graphics.Dc,
        cx as Lang.Number,
        horizonY as Lang.Number,
        isRise as Lang.Boolean
    ) as Void {
        dc.setColor(isRise ? SUN_DAY_COLOR : SUN_NIGHT_COLOR, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.drawLine(cx - 7, horizonY, cx + 8, horizonY);
        dc.drawArc(cx, horizonY, 4, Graphics.ARC_COUNTER_CLOCKWISE, 0, 180);
        dc.drawLine(cx - 6, horizonY - 5, cx - 4, horizonY - 3);
        dc.drawLine(cx + 6, horizonY - 5, cx + 4, horizonY - 3);

        var top = horizonY - 12;
        var bottom = horizonY - 6;
        dc.drawLine(cx, top, cx, bottom + 1);
        var tipY = isRise ? top : bottom;
        var wingY = isRise ? top + 2 : bottom - 2;
        dc.drawLine(cx, tipY, cx - 3, wingY + (isRise ? 1 : -1));
        dc.drawLine(cx, tipY, cx + 3, wingY + (isRise ? 1 : -1));
    }

    // Recomputed hourly, and at once when the timezone changes. While there is
    // no location yet, retried on every render (once a minute).
    private function updateSunTimes(clockTime as System.ClockTime) as Lang.Boolean {
        var key = (Time.now().value() / 3600) * 100 + clockTime.timeZoneOffset / 900;
        if (key == _sunCacheKey) { return true; }

        var location = getSunLocation();
        if (location == null) { return false; }

        var now = Time.now();
        var tomorrow = now.add(new Time.Duration(Gregorian.SECONDS_PER_DAY));
        var sunrise = Weather.getSunrise(location, now);
        var sunset = Weather.getSunset(location, now);
        var nextSunrise = Weather.getSunrise(location, tomorrow);
        if (sunrise == null || sunset == null) { return false; }

        _sunriseHour = localHour(sunrise);
        _sunsetHour = localHour(sunset);
        _nextSunriseHour = (nextSunrise != null) ? localHour(nextSunrise) : _sunriseHour;
        _sunCacheKey = key;
        return true;
    }

    private function localHour(moment as Time.Moment) as Lang.Float {
        var info = Gregorian.info(moment, Time.FORMAT_SHORT);
        return info.hour + info.min / 60.0;
    }

    // Both sources are always null without the Positioning permission.
    private function getSunLocation() as Position.Location or Null {
        var conditions = Weather.getCurrentConditions();
        if (conditions != null && conditions.observationLocationPosition != null) {
            _sunLocation = conditions.observationLocationPosition;
        } else {
            var activity = Activity.getActivityInfo();
            if (activity != null && activity.currentLocation != null) {
                _sunLocation = activity.currentLocation;
            }
        }
        return _sunLocation;
    }

    private function drawDateBlock(
        dc as Graphics.Dc,
        centerClockDeg as Lang.Float,
        spanDeg as Lang.Float,
        rInner as Lang.Number,
        rOuter as Lang.Number
    ) as Void {
        var startDeg = centerClockDeg - spanDeg / 2.0;
        var endDeg = centerClockDeg + spanDeg / 2.0;
        var startRad = startDeg * Math.PI / 180.0;
        var endRad = endDeg * Math.PI / 180.0;

        fillDateBlockStipple(dc, centerClockDeg, spanDeg, rInner, rOuter, 0x555555);

        dc.setPenWidth(1);

        var startMath = wrapDeg(90.0 - startDeg);
        var endMath = wrapDeg(90.0 - endDeg);
        dc.setColor(0xAAAAAA, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(_cx, _cy, rInner, Graphics.ARC_CLOCKWISE, startMath, endMath);

        var ss = Math.sin(startRad);
        var cs = Math.cos(startRad);
        dc.setColor(0x555555, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(
            _cx + ss * rInner, _cy - cs * rInner,
            _cx + ss * rOuter, _cy - cs * rOuter
        );

        var se = Math.sin(endRad);
        var ce = Math.cos(endRad);
        dc.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(
            _cx + se * rInner, _cy - ce * rInner,
            _cx + se * rOuter, _cy - ce * rOuter
        );
    }

    private function fillDateBlockStipple(
        dc as Graphics.Dc,
        centerClockDeg as Lang.Float,
        spanDeg as Lang.Float,
        rInner as Lang.Number,
        rOuter as Lang.Number,
        color as Lang.Number
    ) as Void {
        var halfSpanRad = spanDeg / 2.0 * Math.PI / 180.0;
        var tanHalf = Math.tan(halfSpanRad);
        var rInner2 = rInner * rInner;
        var rOuter2 = rOuter * rOuter;

        dc.setColor(color, Graphics.COLOR_TRANSPARENT);

        for (var y = _cy + rInner; y <= _cy + rOuter; y++) {
            var dy = y - _cy;
            var dySq = dy * dy;
            var maxDx = (tanHalf * dy).toNumber() + 1;
            var xStart = _cx - maxDx;
            var xEnd = _cx + maxDx;
            for (var x = xStart; x <= xEnd; x++) {
                if (((x + y) & 1) == 0) { continue; }
                var dx = x - _cx;
                var r2 = dx * dx + dySq;
                if (r2 < rInner2 || r2 > rOuter2) { continue; }
                dc.drawPoint(x, y);
            }
        }
    }

    private function drawIndicatorBackground(
        dc as Graphics.Dc,
        cx as Lang.Number,
        cy as Lang.Number,
        r as Lang.Number
    ) as Void {
        var outerR = r + 4;
        dc.setColor(NIGHT_BG_COLOR, NIGHT_BG_COLOR);
        dc.fillCircle(cx, cy, outerR);

        dc.setPenWidth(1);
        dc.setColor(0xAAAAAA, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, outerR, Graphics.ARC_CLOCKWISE, 45, 225);
        dc.setColor(0x555555, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, outerR, Graphics.ARC_CLOCKWISE, 225, 45);
    }

    private function drawRingIndicator(
        dc as Graphics.Dc,
        cx as Lang.Number,
        cy as Lang.Number,
        r as Lang.Number,
        value as Lang.Number or Null,
        color as Lang.Number
    ) as Void {
        var total = 16;
        var filled = 0;
        if (value != null) {
            filled = ((value * total) / 100).toNumber();
            if (filled > total) { filled = total; }
            if (filled < 0) { filled = 0; }
        }

        var pitch = 360.0 / total;
        var dashRatio = 0.7;
        var dashDeg = pitch * dashRatio;

        for (var i = 0; i < total; i++) {
            var startClock = i * pitch;
            var endClock = startClock + dashDeg;
            var startMath = wrapDeg(90.0 - startClock);
            var endMath = wrapDeg(90.0 - endClock);

            var done = i < filled;
            dc.setPenWidth(done ? 2 : 1);
            dc.setColor(done ? color : 0x555555, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(cx, cy, r, Graphics.ARC_CLOCKWISE, startMath, endMath);
        }
        dc.setPenWidth(1);
    }

    private function getHeartRate() as Lang.Number or Null {
        if (!(Toybox has :SensorHistory) || !(SensorHistory has :getHeartRateHistory)) {
            return null;
        }
        var iter = SensorHistory.getHeartRateHistory({
            :period => 10,
            :order => SensorHistory.ORDER_NEWEST_FIRST
        });
        return firstValidSample(iter);
    }

    private function getStressLevel() as Lang.Number or Null {
        if (!(Toybox has :SensorHistory) || !(SensorHistory has :getStressHistory)) {
            return null;
        }
        var iter = SensorHistory.getStressHistory({
            :period => 10,
            :order => SensorHistory.ORDER_NEWEST_FIRST
        });
        return firstValidSample(iter);
    }

    private function getBodyBatteryLevel() as Lang.Numeric or Null {
        if (!(Toybox has :SensorHistory) || !(SensorHistory has :getBodyBatteryHistory)) {
            return null;
        }
        var iter = SensorHistory.getBodyBatteryHistory({
            :period => 10,
            :order => SensorHistory.ORDER_NEWEST_FIRST
        });
        return firstValidSample(iter);
    }

    private function firstValidSample(iter as SensorHistory.SensorHistoryIterator or Null) as Lang.Numeric or Null {
        var entry = firstValidEntry(iter);
        return (entry != null) ? entry.data : null;
    }

    private function firstValidEntry(
        iter as SensorHistory.SensorHistoryIterator or Null
    ) as SensorHistory.SensorSample or Null {
        if (iter == null) { return null; }
        for (var i = 0; i < 10; i++) {
            var sample = iter.next();
            if (sample == null) { return null; }
            if (sample.data != null) { return sample; }
        }
        return null;
    }

    private function drawDigitalTime(dc as Graphics.Dc, clockTime as System.ClockTime) as Void {
        var text = formatClock(clockTime.hour, clockTime.min);
        dc.setColor(INACTIVE_TEXT_COLOR, Graphics.COLOR_TRANSPARENT);
        drawSegmentText(
            dc,
            _cx - segmentTextWidth(text, SEG_LARGE) / 2,
            _cy - 44 - SEG_LARGE[1] / 2,
            text,
            SEG_LARGE
        );
    }

    private function segmentTextWidth(text as Lang.String, size as Lang.Array<Lang.Number>) as Lang.Number {
        var chars = text.toCharArray();
        var w = -size[3];
        for (var i = 0; i < chars.size(); i++) {
            w += ((chars[i] == ':') ? size[2] : size[0]) + size[3];
        }
        return w;
    }

    // Seven-segment text drawn by hand in the current color: the device has no
    // LCD-style font. Supports digits, ':' and '-'.
    private function drawSegmentText(
        dc as Graphics.Dc,
        x as Lang.Number,
        y as Lang.Number,
        text as Lang.String,
        size as Lang.Array<Lang.Number>
    ) as Void {
        var chars = text.toCharArray();
        var h = size[1];
        var t = size[2];
        for (var i = 0; i < chars.size(); i++) {
            var ch = chars[i];
            if (ch == ':') {
                var inset = h / 4 + 1;
                dc.fillRectangle(x, y + inset, t, t);
                dc.fillRectangle(x, y + h - inset - t, t, t);
                x += t + size[3];
            } else {
                var mask = (ch == '-') ? 0x40 : SEG_DIGITS[ch.toNumber() - '0'.toNumber()];
                drawSegmentDigit(dc, x, y, mask, size);
                x += size[0] + size[3];
            }
        }
    }

    // Built from 1px strips, each shorter than the last, to get clean mitred
    // ends; fillPolygon is ragged at this size.
    private function drawSegmentDigit(
        dc as Graphics.Dc,
        x as Lang.Number,
        y as Lang.Number,
        mask as Lang.Number,
        size as Lang.Array<Lang.Number>
    ) as Void {
        var w = size[0];
        var h = size[1];
        var t = size[2];
        var right = x + w - 1;
        var bottom = y + h - 1;
        for (var i = 0; i < t; i++) {
            var barW = w - 2 * (i + 1);
            if ((mask & 0x01) != 0) { dc.fillRectangle(x + i + 1, y + i, barW, 1); }
            if ((mask & 0x08) != 0) { dc.fillRectangle(x + i + 1, bottom - i, barW, 1); }

            var top = i + 1;
            var len = h / 2 - 1 - (i >= t / 2 ? i - t / 2 + 1 : 0) - top;
            if ((mask & 0x20) != 0) { dc.fillRectangle(x + i, y + top, 1, len); }
            if ((mask & 0x02) != 0) { dc.fillRectangle(right - i, y + top, 1, len); }
            if ((mask & 0x10) != 0) { dc.fillRectangle(x + i, bottom - top - len + 1, 1, len); }
            if ((mask & 0x04) != 0) { dc.fillRectangle(right - i, bottom - top - len + 1, 1, len); }

            if ((mask & 0x40) != 0) {
                var inset = t - 1 + ((t > 2 && (i == 0 || i == t - 1)) ? 1 : 0);
                dc.fillRectangle(x + inset, y + h / 2 - t / 2 + i, w - 2 * inset, 1);
            }
        }
    }

    private function formatClock(hour as Lang.Number, min as Lang.Number) as Lang.String {
        var h = hour;
        if (!System.getDeviceSettings().is24Hour) {
            h = h % 12;
            if (h == 0) { h = 12; }
        }
        return h.toString() + ":" + min.format("%02d");
    }

    private function drawWeather(dc as Graphics.Dc) as Void {
        if (!(Toybox has :Weather)) {
            return;
        }
        var conditions = Weather.getCurrentConditions();
        if (conditions == null) {
            return;
        }

        var iconX = _cx + 59;
        var textX = _cx + 74;
        var rowY = _cy - 44;

        if (conditions.condition != null) {
            drawWeatherIcon(dc, iconX, rowY, conditions.condition);
        }
        if (conditions.temperature != null) {
            // Always reported in Celsius.
            var temp = conditions.temperature;
            if (System.getDeviceSettings().temperatureUnits == System.UNIT_STATUTE) {
                temp = temp * 1.8 + 32;
            }
            var tempStr = Math.round(temp).toNumber().toString() + "°";
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                textX, rowY,
                Graphics.FONT_XTINY,
                tempStr,
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER
            );
        }
    }

    private function drawWeatherIcon(dc as Graphics.Dc, cx as Lang.Number, cy as Lang.Number, condition as Lang.Number) as Void {
        var cat = weatherCategory(condition);
        dc.setColor(0xAAAAAA, Graphics.COLOR_TRANSPARENT);

        if (cat == 0) {
            dc.fillCircle(cx, cy, 3);
            dc.setPenWidth(1);
            for (var i = 0; i < 8; i++) {
                var a = i * Math.PI / 4;
                var s = Math.sin(a);
                var c = Math.cos(a);
                dc.drawLine(
                    cx + s * 5, cy - c * 5,
                    cx + s * 7, cy - c * 7
                );
            }
        } else if (cat == 2 || cat == 3) {
            dc.fillCircle(cx - 3, cy - 2, 3);
            dc.fillCircle(cx + 1, cy - 4, 4);
            dc.fillCircle(cx + 4, cy - 2, 3);
            dc.fillRectangle(cx - 6, cy - 1, 12, 2);
            if (cat == 2) {
                dc.fillCircle(cx - 3, cy + 4, 1);
                dc.fillCircle(cx, cy + 5, 1);
                dc.fillCircle(cx + 3, cy + 4, 1);
            } else {
                dc.fillCircle(cx - 3, cy + 4, 1);
                dc.fillCircle(cx, cy + 6, 1);
                dc.fillCircle(cx + 3, cy + 4, 1);
            }
        } else {
            dc.fillCircle(cx - 3, cy + 1, 3);
            dc.fillCircle(cx + 1, cy - 1, 4);
            dc.fillCircle(cx + 4, cy + 1, 3);
            dc.fillRectangle(cx - 6, cy + 2, 12, 2);
        }
    }

    // 0 sun, 1 cloud, 2 rain, 3 snow. A mere chance of precipitation stays a cloud.
    private function weatherCategory(condition as Lang.Number) as Lang.Number {
        switch (condition) {
            case Weather.CONDITION_CLEAR:
            case Weather.CONDITION_FAIR:
            case Weather.CONDITION_MOSTLY_CLEAR:
                return 0;
            case Weather.CONDITION_RAIN:
            case Weather.CONDITION_LIGHT_RAIN:
            case Weather.CONDITION_HEAVY_RAIN:
            case Weather.CONDITION_DRIZZLE:
            case Weather.CONDITION_LIGHT_SHOWERS:
            case Weather.CONDITION_SHOWERS:
            case Weather.CONDITION_HEAVY_SHOWERS:
            case Weather.CONDITION_SCATTERED_SHOWERS:
            case Weather.CONDITION_THUNDERSTORMS:
            case Weather.CONDITION_SCATTERED_THUNDERSTORMS:
            case Weather.CONDITION_FREEZING_RAIN:
            case Weather.CONDITION_HAIL:
            case Weather.CONDITION_UNKNOWN_PRECIPITATION:
            case Weather.CONDITION_TROPICAL_STORM:
            case Weather.CONDITION_HURRICANE:
                return 2;
            case Weather.CONDITION_SNOW:
            case Weather.CONDITION_LIGHT_SNOW:
            case Weather.CONDITION_HEAVY_SNOW:
            case Weather.CONDITION_FLURRIES:
            case Weather.CONDITION_ICE_SNOW:
            case Weather.CONDITION_SLEET:
            case Weather.CONDITION_WINTRY_MIX:
            case Weather.CONDITION_RAIN_SNOW:
            case Weather.CONDITION_LIGHT_RAIN_SNOW:
            case Weather.CONDITION_HEAVY_RAIN_SNOW:
                return 3;
        }
        return 1;
    }

    private function drawWeekdays(dc as Graphics.Dc, info as Gregorian.Info) as Void {
        var labels = ["M", "T", "W", "T", "F", "S", "S"];
        var dowInfo = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var dayIdx = (dowInfo.day_of_week + 5) % 7;

        var startAngle = 140.0 * Math.PI / 180.0;
        var spanAngle = 80.0 * Math.PI / 180.0;
        var radius = 98;

        for (var i = 0; i < 7; i++) {
            var angle = startAngle + spanAngle - ((i + 0.5).toFloat() / 7.0) * spanAngle;
            var s = Math.sin(angle);
            var c = Math.cos(angle);
            var x = _cx + s * radius;
            var y = _cy - c * radius;

            var color = (i == dayIdx) ? 0xAA0000 : INACTIVE_TEXT_COLOR;
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);

            if (_weekdayFont != null) {
                var clockDeg = angle * 180.0 / Math.PI;
                var baseAngle = 180.0 - clockDeg;
                while (baseAngle < 0.0) { baseAngle += 360.0; }
                while (baseAngle >= 360.0) { baseAngle -= 360.0; }
                var xn = x.toNumber();
                var yn = y.toNumber();
                for (var pass = 0; pass < 2; pass++) {
                    var dx = (pass == 0) ? 0 : 1;
                    dc.drawAngledText(
                        xn + dx,
                        yn,
                        _weekdayFont,
                        labels[i],
                        Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER,
                        baseAngle
                    );
                }
            } else {
                dc.setColor(0xFF0000, Graphics.COLOR_TRANSPARENT);
                dc.drawText(
                    x.toNumber(),
                    y.toNumber(),
                    Graphics.FONT_XTINY,
                    labels[i],
                    Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
                );
            }
        }
    }

    // The slot is left unpainted rather than filled, so the dial shows through.
    // Pieces overlap by 1px to avoid anti-aliasing seams.
    private function drawHand(
        dc as Graphics.Dc,
        angle as Lang.Float,
        length as Lang.Float,
        widest as Lang.Number
    ) as Void {
        var s = Math.sin(angle);
        var c = Math.cos(angle);

        var hw = widest / 2.0;
        var bw = widest * 0.16;
        var cut = widest * 0.15;
        var base = -(PIVOT_R - HAND_BASE_INSET).toFloat();
        var shoulder = length * 0.75;
        var slotFrom = (PIVOT_R + CUTOUT_GAP).toFloat();
        var slotTo = length * 0.65;
        var slope = (hw - bw) / (shoulder - base);
        var wFrom = bw + slope * (slotFrom - base);
        var wTo = bw + slope * (slotTo - base);

        dc.setAntiAlias(true);
        dc.setColor(HAND_COLOR, Graphics.COLOR_TRANSPARENT);
        // Points are [distance from the axis, sideways offset].
        fillHandPoly(dc, s, c, [[base, -bw], [slotFrom, -wFrom], [slotFrom, wFrom], [base, bw]]);
        fillHandPoly(dc, s, c, [
            [slotTo, -wTo], [shoulder, -hw], [length, 0.0], [shoulder, hw], [slotTo, wTo]
        ]);
        for (var side = -1; side <= 1; side += 2) {
            fillHandPoly(dc, s, c, [
                [slotFrom - 1, side * cut],
                [slotFrom - 1, side * (wFrom - slope)],
                [slotTo + 1, side * (wTo + slope)],
                [slotTo + 1, side * cut]
            ]);
        }
        dc.setAntiAlias(false);
    }

    private function fillHandPoly(
        dc as Graphics.Dc,
        s as Lang.Float,
        c as Lang.Float,
        local as Lang.Array
    ) as Void {
        var n = local.size();
        var poly = new [n];
        for (var i = 0; i < n; i++) {
            var along = local[i][0];
            var side = local[i][1];
            poly[i] = [_cx + s * along + c * side, _cy - c * along + s * side];
        }
        dc.fillPolygon(poly);
    }
}
