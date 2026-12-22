using Toybox.Application;
using Toybox.WatchUi;

class AnalogApp extends Application.AppBase {

    private var _view as AnalogView or Null;

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() {
        _view = new AnalogView();
        return [ _view, new AnalogDelegate(_view) ];
    }

    function getSettingsView() {
        return [ new SettingsView(), new SettingsDelegate() ];
    }

    function onSettingsChanged() {
        if (_view != null) {
            _view.invalidateBuffer();
        }
        WatchUi.requestUpdate();
    }
}
