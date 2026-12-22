using Toybox.WatchUi;
using Toybox.Application;
using Toybox.Lang;

const OFFSETS = [
    -720, -660, -600, -570, -540, -480, -420, -360, -300, -240, -210, -180,
    -150, -120, -60, 0, 60, 120, 180, 210, 240, 270, 300, 330, 345,
    360, 390, 420, 480, 525, 540, 570, 600, 630, 660, 720, 765, 780, 825, 840
];

function formatOffset(minutes as Lang.Number) as Lang.String {
    var sign = minutes >= 0 ? "+" : "-";
    var abs = minutes < 0 ? -minutes : minutes;
    var h = abs / 60;
    var m = abs % 60;
    if (m == 0) {
        return sign + h.toString() + "h";
    }
    var mm = m < 10 ? "0" + m.toString() : m.toString();
    return sign + h.toString() + ":" + mm;
}

function getEnabledProp() as Lang.Boolean {
    var v = Application.Properties.getValue("altHandEnabled");
    return v != null ? v : true;
}

function getOffsetProp() as Lang.Number {
    var v = Application.Properties.getValue("altHandOffsetMin");
    return v != null ? v : 180;
}

class SettingsView extends WatchUi.Menu2 {
    private var _offsetItem;

    function initialize() {
        Menu2.initialize({:title => "Settings"});

        addItem(new WatchUi.ToggleMenuItem(
            "Alt Timezone",
            null,
            "altHandEnabled",
            getEnabledProp(),
            null
        ));

        _offsetItem = new WatchUi.MenuItem(
            "UTC Offset",
            formatOffset(getOffsetProp()),
            "altHandOffsetMin",
            null
        );
        addItem(_offsetItem);
    }

    function onShow() as Void {
        Menu2.onShow();
        _offsetItem.setSubLabel(formatOffset(getOffsetProp()));
    }
}

class SettingsDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id.equals("altHandEnabled")) {
            var toggle = item as WatchUi.ToggleMenuItem;
            Application.Properties.setValue("altHandEnabled", toggle.isEnabled());
        } else if (id.equals("altHandOffsetMin")) {
            WatchUi.pushView(
                new OffsetMenu(),
                new OffsetMenuDelegate(),
                WatchUi.SLIDE_LEFT
            );
        }
    }
}

class OffsetMenu extends WatchUi.Menu2 {
    function initialize() {
        Menu2.initialize({:title => "UTC Offset"});
        var current = getOffsetProp();
        for (var i = 0; i < OFFSETS.size(); i++) {
            var off = OFFSETS[i];
            var label = formatOffset(off);
            if (off == current) {
                label = label + " ✓";
            }
            addItem(new WatchUi.MenuItem(label, null, off, null));
        }
    }
}

class OffsetMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        Application.Properties.setValue("altHandOffsetMin", item.getId() as Lang.Number);
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}
