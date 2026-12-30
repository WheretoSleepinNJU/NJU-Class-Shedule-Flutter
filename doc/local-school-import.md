# 本地学校导入测试

联调本地学校配置、验证手选学期或排查新旧客户端脚本差异。

<!-- topic {"group":"功能","applies_to":["api/schoolList.json","api/tools","lib/Pages/Import","lib/Resources/Config.dart","lib/Utils/OnlineImportService.dart","lib/Models/CourseTableModel.dart","lib/Pages/CourseTable/CourseTablePresenter.dart","test/scripts/seu_manual_term_script.test.js","test/Utils/manual_term_test.dart"]} -->

导入页通过 `Config.USE_LOCAL_IMPORT_CONFIG` 决定配置来源：默认读取线上配置；设置 `--dart-define=USE_LOCAL_IMPORT_CONFIG=true` 后，读取打包资源 `api/schoolList.json`。导入解析脚本和手动学期脚本均按配置加载：本地模式取 `extractJSfile*`、`manualExtractScript` 或 `manualTermScript` URL 的最后一个路径段，从 `api/tools/<文件名>.js` 读取；线上模式则请求配置中的完整 URL。启用 `manualTermSelection` 的学校可配置 `manualTermScript`，脚本应返回经过 `encodeURIComponent` 的标准学期数组，至少包含 `dm`、`name`、`start` 和 `selected` 字段。学校专用接口及原始响应结构留在对应学校脚本中。

## 测试流程

1. 修改 `api/schoolList.json`，为待测学校配置正确的 `initialUrl`、`redirectUrl`、`targetUrl`、平台对应的 `extractJSfile*`，以及需要时的 `manualTermScript`。
2. 将脚本放在 `api/tools/`，并确保配置 URL 最后一段与文件名完全一致。`http://127.0.0.1/<file>.js` 可以作为占位 URL；本地模式不会请求这个地址，也不需要启动本地 HTTP 服务。
3. 确认解析脚本返回经过 `encodeURIComponent` 的课程 JSON，字段格式参照 README 中的课程导入协议；手动学期脚本返回经过编码的标准学期数组。
4. 启动：

   ```bash
   .fvm/flutter_sdk/bin/flutter run --dart-define=USE_LOCAL_IMPORT_CONFIG=true
   ```

   已经完成依赖解析时使用 `--no-pub`：

   ```bash
   .fvm/flutter_sdk/bin/flutter run --no-pub --dart-define=USE_LOCAL_IMPORT_CONFIG=true
   ```

5. 在导入页选择目标学校，完成真实登录并检查课程、周次、星期、开始节数、持续节数、教师和地点。

## 东南大学手选学期

先发布学期列表脚本 `seubksjw_terms.js` 和新版解析脚本 `seubksjw_manual.js`，再更新线上学校配置的 `manualTermScript` 和 `manualExtractScript`。新版优先读取后者，旧客户端继续通过各平台的 `extractJSfile*` 加载原有 `seubksjw.js` 自动导入，避免已发布版本误用新协议。

- 选非默认学期，核对请求中的学期代码、课程和第一周日期。只有名称时按列表匹配代码。请求失败或响应异常应留在原课表，明确返回空课程数组才允许保存空表。
- 切回原课表确认当前周未变。`weekIndex` 是全局设置，只有教务接口确认属于当前学期且开学日已知时才允许校准。历史或未来学期只保存自己的日期。
- 校历缺失时，只有当前学期允许按当天日期补查一次周次。无法确定开学日时提示手动核对，不能沿用学校配置的静态日期。

本地模式仅切换配置与脚本来源。WebView 仍访问真实教务系统，需要登录凭据和学校要求的网络环境。
