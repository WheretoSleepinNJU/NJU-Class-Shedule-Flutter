# 学校课表导入

新增学校或调整导入脚本时，核对配置、解析入口和保存流程。

<!-- topic {"group":"功能","applies_to":["api","lib/Pages/Import","lib/Utils/OnlineImportService.dart"]} -->

先查 [学校支持说明](../README.md#如何支持更多学校) 和 [学校列表](../api/schoolList.json)。对照目标学校的登录地址、跳转条件和各平台脚本地址，在 [解析脚本目录](../api/tools) 核对实际返回的课程字段。

页面流程见 [ImportView](../lib/Pages/Import/ImportView.dart) 和 [ImportFromBEView](../lib/Pages/Import/ImportFromBEView.dart)。核对 [保存逻辑](../lib/Utils/OnlineImportService.dart) 后，用目标学校账号验证课程周次、节次、地点和开学周一。联调时确认客户端实际加载的线上配置和脚本版本。
