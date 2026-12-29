import 'dart:io';
import '../../core/alarm/morning_alarms.dart';
import 'MorningAlarmView.dart';
import '../../generated/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../../Utils/Analytics.dart';
import 'package:share_extend/share_extend.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:dio/dio.dart';
import '../ManageTable/ManageTableView.dart';
import '../Import/ImportView.dart';

// import '../AllCourse/AllCourseView.dart';
import '../Lecture/LecturesView.dart';
import '../About/AboutView.dart';
import '../AddCourse/AddCourseView.dart';
import 'MoreSettingsView.dart';
import 'BackgroundSettingsView.dart';
import 'WidgetSettingsView.dart';
import '../Share/ShareView.dart';
import '../../Components/Toast.dart';
import '../../Resources/Config.dart';
import '../../Resources/Url.dart';

import 'Widgets/WeekChanger.dart';
import '../../core/widget_data/utils/widget_refresh_helper.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({Key? key}) : super(key: key);

  @override
  _SettingsViewState createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(S.of(context).settings_title),
      ),
      body: SafeArea(
          child: SingleChildScrollView(
              child: Column(
                  children: ListTile.divideTiles(context: context, tiles: [
        ListTile(
          title: Text(S.of(context).import_manually_title),
          subtitle: Text(S.of(context).import_manually_subtitle),
          onTap: () {
            Analytics.onEvent(
                "class_import", {"type": "manual", "action": "show"});
            Navigator.of(context).push(MaterialPageRoute(
                builder: (BuildContext context) => const AddView()));
          },
        ),
        ListTile(
          title: Text(S.of(context).import_title),
          subtitle: Text(S.of(context).import_subtitle),
          onTap: () async {
            Analytics.onEvent(
                "class_import", {"type": "auto", "action": "show"});
            bool? status = await Navigator.of(context).push(MaterialPageRoute(
                builder: (BuildContext context) => const ImportView()));
            if (status == true) Navigator.of(context).pop(status);
          },
        ),
        //TODO: 全校课程
        if (MorningAlarms.supported)
          ListenableBuilder(
            listenable: MorningAlarms.instance,
            builder: (context, _) {
              final alarms = MorningAlarms.instance;
              return ListTile(
                title: const Text('早课起床提醒'),
                subtitle: Text(alarms.error ?? (alarms.enabled
                    ? '已开启 · 提前 ${alarms.lead} 分钟'
                    : '按每天第一节早课设置闹钟')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const MorningAlarmView())),
              );
            },
          ),
        // ListTile(
        //   title: Text(S.of(context).all_course_title),
        //   subtitle: Text(S.of(context).all_course_subtitle),
        //   onTap: () async {
        //     Analytics.onEvent(
        //         "class_import", {"type": "all", "action": "show"});
        //     bool? status = await Navigator.of(context).push(
        //         MaterialPageRoute(
        //             builder: (BuildContext context) => const AllCourseView()));
        //     if (status == true) Navigator.of(context).pop(status);
        //   },
        // ),
        ListTile(
          title: Text(S.of(context).view_lecture_title),
          subtitle: Text(S.of(context).view_lecture_subtitle),
          onTap: () async {
            Analytics.onEvent(
                "class_import", {"type": "lecture", "action": "show"});
            bool? status = await Navigator.of(context).push(MaterialPageRoute(
                builder: (BuildContext context) => const LectureView()));
            if (status == true) Navigator.of(context).pop(status);
          },
        ),
        // ListTile(
        //   title: Text(S.of(context).import_from_NJU_title),
        //   subtitle: Text(S.of(context).import_from_NJU_subtitle),
        //   onTap: () async {
        //     bool status = await Navigator.of(context).push(
        //         MaterialPageRoute(
        //             builder: (BuildContext context) => ImportView()));
        //     if (status == true) Navigator.of(context).pop(status);
        //   },
        // ),
        // ListTile(
        //   title: Text(S.of(context).import_from_NJU_cer_title),
        //   subtitle: Text(S.of(context).import_from_NJU_cer_subtitle),
        //   onTap: () async {
        //     bool status = await Navigator.of(context).push(
        //         MaterialPageRoute(
        //             builder: (BuildContext context) =>
        //                 ImportFromWebView()));
        //     if (status == true) Navigator.of(context).pop(status);
        //   },
        // ),
        // ListTile(
        //   title: Text(S.of(context).import_from_NJU_xk_title),
        //   subtitle: Text(S.of(context).import_from_NJU_xk_subtitle),
        //   onTap: () async {
        //     bool? status = await Navigator.of(context).push(
        //         MaterialPageRoute(
        //             builder: (BuildContext context) =>
        //                 ImportFromXKView()));
        //     if (status == true) Navigator.of(context).pop(status);
        //   },
        // ),
        ListTile(
          title: Text(S.of(context).import_or_export_title),
          subtitle: Text(S.of(context).import_or_export_subtitle),
          onTap: () {
            Analytics.onEvent("qr_import", {"action": "show"});
            Navigator.of(context).push(MaterialPageRoute(
                builder: (BuildContext context) => const ShareView()));
          },
        ),
        ListTile(
          title: Text(S.of(context).manage_table_title),
          subtitle: Text(S.of(context).manage_table_subtitle),
          onTap: () {
            Analytics.onEvent("schedule_manage", {"action": "show"});
            Navigator.of(context).push(MaterialPageRoute(
                builder: (BuildContext context) => const ManageTableView()));
          },
        ),
        ListTile(
          key: const ValueKey('background-settings'),
          title: Text(S.of(context).background_settings_title),
          subtitle: Text(S.of(context).background_settings_subtitle),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const BackgroundSettingsView())),
        ),
        ListTile(
          title: Text(S.of(context).more_settings_title),
          subtitle: Text(S.of(context).more_settings_subtitle),
          onTap: () {
            Analytics.onEvent("more_setting", {"action": "show"});
            Navigator.of(context).push(MaterialPageRoute(
                builder: (BuildContext context) => const MoreSettingsView()));
          },
        ),
        // Widget settings - 具备原生小组件实现的平台（iOS / Android）
        if (WidgetRefreshHelper.isSupportedPlatform)
          ListTile(
            title: Text(S.of(context).widget_and_live_activity_settings_title),
            subtitle:
                Text(S.of(context).widget_and_live_activity_settings_subtitle),
            onTap: () {
              Analytics.onEvent("widget_setting", {"action": "show"});
              Navigator.of(context).push(MaterialPageRoute(
                  builder: (BuildContext context) =>
                      const WidgetSettingsView()));
            },
          ),
        const WeekChanger(),
        ListTile(
          title: Text(S.of(context).share_title),
          subtitle: Text(S.of(context).share_subtitle),
          onTap: () {
            Analytics.onEvent("app_share", {"action": "show"});
            ShareExtend.share(S.of(context).share_content, "text");
          },
        ),
        ListTile(
          title: Text(S.of(context).report_title),
          subtitle: Text(S.of(context).report_subtitle),
          onTap: () async {
            Analytics.onEvent("group_add", {"action": "show"});
            bool status = false;
            if (Platform.isIOS) {
              status = await _launchURL(Url.QQ_GROUP_APPLE_URL);
            } else if (Platform.isAndroid) {
              status = await _launchURL(Url.QQ_GROUP_ANDROID_URL);
            } else if (Platform.operatingSystem == 'ohos') {
              status = await _launchURL(Url.QQ_GROUP_OHOS_URL);
            }
            if (!status) {
              Toast.showToast(S.of(context).QQ_open_fail_toast, context);
            }
          },
          onLongPress: () async {
            Analytics.onEvent("group_add", {"action": "copy"});
            if (Platform.isIOS) {
              await Clipboard.setData(
                  const ClipboardData(text: Config.IOS_GROUP));
            } else if (Platform.isAndroid) {
              await Clipboard.setData(
                  const ClipboardData(text: Config.ANDROID_GROUP));
            } else if (Platform.operatingSystem == 'ohos') {
              await Clipboard.setData(
                  const ClipboardData(text: Config.OHOS_GROUP));
            }
            Toast.showToast(S.of(context).QQ_copy_success_toast, context);
          },
        ),
        FutureBuilder<bool>(
            future: _shouldShowDonate(),
            builder: (BuildContext context, AsyncSnapshot<bool> snapshot) {
              if (snapshot.hasData && snapshot.data == false) {
                return Container(width: 0, height: 0);
              }
              return ListTile(
                  title: Text(S.of(context).donate_title),
                  subtitle: Text(S.of(context).donate_subtitle),
                  onTap: () async {
                    Analytics.onEvent("donate_click", {"action": "show"});
                    bool status = false;
                    if (Platform.isIOS) {
                      status = await _launchURL(Url.URL_APPLE);
                    } else if (Platform.isAndroid) {
                      status = await _launchURL(Url.URL_ANDROID);
                    } else if (Platform.operatingSystem == 'ohos') {
                      status = await _launchURL(Url.URL_OHOS);
                    }
                    if (!status) {
                      Toast.showToast(S.of(context).pay_open_fail_toast, context);
                    }
                  });
            }),
        ListTile(
          title: Text(S.of(context).about_title),
          subtitle: FutureBuilder<String>(
              future: _getVersion(),
              builder: (BuildContext context, AsyncSnapshot<String> snapshot) {
                if (!snapshot.hasData) {
                  return Container();
                } else {
                  return Text(snapshot.data! + S.of(context).flutter_lts);
                }
              }),
          onTap: () {
            Analytics.onEvent("about_click", {"action": "show"});
            Navigator.of(context).push(MaterialPageRoute(
                builder: (BuildContext context) => const AboutView()));
          },
        )
      ]).toList()))),
    );
  }

  Future<bool> _shouldShowDonate() async {
    if (!Platform.isIOS) {
      return true;
    }
    try {
      String currentVersion = await _getVersion();
      final dio = Dio();
      final response = await dio.get('${Url.UPDATE_ROOT}/showDonate.json');
      return response.data[currentVersion] ?? false;
    } catch (e) {
      return false;
    }
  }

  Future<String> _getVersion() async {
    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    return packageInfo.version;
  }

  Future<bool> _launchURL(String url) async {
    if (await canLaunch(url)) {
      await launch(url);
      return true;
    } else {
      return false;
    }
  }
}
