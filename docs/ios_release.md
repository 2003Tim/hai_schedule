# iOS 首版验证与发布

首版沿用移动端教务 WebView 与现有课表、学期归档、离线查看逻辑，支持本科与研究生两个入口。
首页的「体验示例课表」只显示虚构课程，不需要登录，不写入用户课表。iOS 首版不声称提供
Android 的后台定时同步、自动静音或小组件；课前通知也先保持关闭，待独立适配。

## 构建

- 使用 Flutter 3.41.9、CocoaPods 和 Xcode 26 或以上版本。最低部署版本为 iOS 14；
  打包 SDK 版本和用户设备的最低系统版本不是一回事。
- 模拟器：`flutter pub get --enforce-lockfile`、`flutter build ios --simulator --debug --no-pub`。
  在空白 iPhone 模拟器上用 `flutter test --no-pub -d <设备ID> integration_test/ios_demo_test.dart`
  验证冷启动、示例课表切换来源与周次、返回后原课表未改变。此测试不访问教务系统。
- 真机：在 Xcode 打开 `ios/Runner.xcworkspace`，由项目所有者选择签名团队，并在
  Apple Developer 后台确认暂用的 Bundle ID `com.hainanu.haiSchedule`。不要提交签名文件、账号或密码。
- 提交 TestFlight 时，用 `flutter build ipa --release` 构建并上传到 App Store Connect。
  先内部测试；邀请外部测试者前，首个外测版本须通过 TestFlight 审核。

## 真机放行项

1. 初次启动无需登录即可打开示例课表，切换本科、研究生和周次。
2. 使用有权限的本科/研究生测试账号分别导入，核对课程时间、地点、周次和学期。
   切换来源后记录不串；退出重开后开启飞行模式，仍能打开已导入课表。
3. 覆盖教务会话到期、登录失败提示、键盘、权限拒绝和清空已记住凭据。
4. 核对 App Store 隐私标签与实际行为一致，准备隐私政策、支持链接、截图和审核说明。
   审核备注说明从首页如何进入示例；若审核需访问真实同步流程，使用获准的专用测试账号，
   不提交真实学生的个人账号或课表。面向中国大陆分发前核对 App Store Connect 的备案要求。
