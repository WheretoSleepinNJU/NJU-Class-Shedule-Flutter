import '../../../generated/l10n.dart';
import 'package:flutter/material.dart';
import '../../../Resources/Constant.dart';
import 'package:intl/intl.dart';

class WeekTitle extends StatelessWidget {
  final int _maxShowDays;
  final double _weekTitleHeight;
  final double _classTitleWidth;
  final bool _isShowMonth;
  final bool _isShowDate;
  final bool? _isWhiteMode;
  final DateTime _monday;

  const WeekTitle(
      this._maxShowDays,
      this._weekTitleHeight,
      this._classTitleWidth,
      this._isShowMonth,
      this._isShowDate,
      this._isWhiteMode,
      this._monday,
      {Key? key})
      : super(key: key);

  Color? getColor() {
    if (_isWhiteMode == null) {
      return null;
    } else {
      return _isWhiteMode ? Colors.white : Colors.black;
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final nowWeekDay = today.difference(_monday).inDays + 1;
    final format = DateFormat('MM/dd');
    final _dayList = List.generate(7, (i) => format.format(_monday.add(Duration(days: i))));
    List<Widget> _weekTitle = List.generate(
        _maxShowDays,
        (int i) => Expanded(
              child: Container(
                color:
                    i == nowWeekDay - 1 ? Colors.black12 : Colors.transparent,
                height: _isShowDate ? _weekTitleHeight * 1.2 : _weekTitleHeight,
                child: Center(
                  child: _isShowDate
                      ? FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  Constant.WEEK_WITHOUT_BIAS[i],
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: getColor()),
                                ),
                                Text(
                                  _dayList[i],
                                  style: TextStyle(
                                      fontSize: 10, color: getColor()),
                                )
                              ]))
                      : Center(
                          child: Text(
                            Constant.WEEK_WITHOUT_BIAS_WITHOUT_PRE[i],
                            style: TextStyle(color: getColor()),
                          ),
                        ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 3),
              ),
            ));

    _weekTitle.insert(
        0,
        SizedBox(
          width: _classTitleWidth,
          child: _isShowMonth
              ? (_isShowDate
                  ? Center(
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              _monday.month.toString() +
                                  S.of(context).month,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: getColor()),
                            ),
                            Text(
                              DateFormat('MMM', 'en_US').format(_monday) + '.',
                              style: TextStyle(fontSize: 10, color: getColor()),
                            )
                          ]),
                    )
                  : Center(
                      child: Text(
                        _monday.month.toString() +
                            S.of(context).month,
                        style: TextStyle(color: getColor()),
                      ),
                    ))
              : Container(width: _classTitleWidth),
        ));
    return Row(children: _weekTitle);
  }
}
