import 'package:scoped_model/scoped_model.dart';
import '../../core/widget_data/utils/widget_refresh_helper.dart';
import '../WeekUtil.dart';

mixin WeekStateModel on Model {
  Future<void> changeWeek(int weekIndex) async {
    await WeekUtil.setNowWeek(weekIndex);
    notifyListeners();
    await WidgetRefreshHelper.refreshAfterWeekChanged();
  }

  Future<int> getWeek() async => (await WeekUtil.read()).actual;

  Future<void> changeTmpWeek(int weekIndex, {int? tableId}) async {
    await WeekUtil.browse(weekIndex, tableId: tableId);
    notifyListeners();
  }

  Future<int> getTmpWeek() async => (await WeekUtil.read()).displayed;
}
