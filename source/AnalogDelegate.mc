using Toybox.WatchUi;

class AnalogDelegate extends WatchUi.WatchFaceDelegate {

    private var _view as AnalogView;

    function initialize(view as AnalogView) {
        WatchFaceDelegate.initialize();
        _view = view;
    }

    // The system stops calling onPartialUpdate after this.
    function onPowerBudgetExceeded(powerInfo as WatchUi.WatchFacePowerInfo) as Void {
        _view.stopPartialUpdates();
    }
}
