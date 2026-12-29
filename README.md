# 念时 · 让一句话变成待办和灵感

原生中文 iOS 应用。SwiftUI + SwiftData，最低部署 iOS 18。应用、控制中心控件和桌面小组件一起打包。不开电脑也可以用；没有 AI 时仍能在本机记录。仅 AI 整理、拆解和连接测试需要连接选择的供应商。设备不支持本地语音识别时，系统转写也可能用到网络。

- [安装、设置与快捷入口](Docs/Guide.md)
- [验收方法与已知限制](Docs/Acceptance.md)
- [最新发布版本](https://github.com/FBKmai/Nianshi/releases/latest) · [构建历史](https://github.com/FBKmai/Nianshi/actions/workflows/ios.yml)

## 桌面语音速记

iOS 18 起，小号和中号均为整卡按钮。首次在「设置 → 语音与快捷入口」授权。添加「念时直录」后，在念时内选择助手和主题；如果希望每张卡片独立设置，添加「念时速记」并长按编辑。两种卡共享同一次录音，点一下开始，再点结束或停顿约 4 秒。录音期间须有实时活动，不自动切换到 App。转写先保存到独立收件箱，再由 AI 或本地规则整理。设备上的卡片更新、签名检查和回执说明见[使用指南](Docs/Guide.md)。

## 从源码构建

macOS 上使用带 XCUIHinge 的 Xcode 27.3 或更新版。工程由 `project.yml` 生成，无第三方 iOS 运行时 SDK。安装 XcodeGen 后，在项目根目录执行：

```sh
mkdir -p build
xcodegen generate
open Nianshi.xcodeproj
```

选择 Nianshi scheme。模拟器上可直接 Run。真机需要在主应用和 `NianshiWidget` 两个 target 里选择同一个签名团队，并使用该团队可用的唯一 Bundle ID，扩展 ID 需要保留主应用前缀。更换团队或签名标识可能导致旧数据和密钥无法访问。

**共享摘要**：两端的 App ID 和描述文件须包含同一个 App Group。默认 `NIANSHI_APP_GROUP_ID=group.com.fbkmai.nianshi`。XcodeGen 会生成双方的 entitlements 与 Info.plist，请在 `project.yml` 改组名后重新生成。不要移动原 SwiftData 数据库到组容器。扩展读取展示摘要和直录外观，用不含正文的回执分别记录两种组件的时间线请求及读取结果。使用多个应用共用的组时，同组应用也可能读到摘要；可在设置里隐藏摘要。

### 持续集成

推送 main 或手动运行「念时 · iOS」。Actions 生成本地 Xcode 工程，先编译和运行测试，再对通用 iOS 真机目标做 Release 构建；`Payload/Nianshi.app` 包含 Widget 扩展。无签名材料时导出 `Nianshi-unsigned.ipa` 及 `SHA256.txt`，**不是已签名包**。查看 `Nianshi-Display` 中的 `summary.json`、`wide-summary.json` 和截图，不要只看绿色状态。`xcode-27` 镜像随 GitHub 更新，如果已移除 27.3，需切换到包含铰链接口的可用版本。

- `App/AI`：三套非流式协议、供应商与钥匙串、结构化回复校验和备用模型。
- `App/Voice`、`Shared`、`Widget`：录音状态机、语音转写、快捷操作和 WidgetKit。
- `App/Calendar`：EventKit 权限、日程回执验证与关联写入。
- `App/Model.swift`、`App/Notebook.swift`：条目、草稿、日期和日历待同步状态。仅本机保存，不创建自有云端账号。
- `App/UI`：速记、清单编辑、核对、回收站、归档与日历。`App/NianshiApp.swift` 管理窗口自适应布局和快捷入口。
- `Tests`、`UITests`：协议与业务单元测试、原生交互、设备条件测试。`Scenario.json` 是指定测试句的脱敏结果，无账号或接口凭据。
- `Tools`：构建选择器、图标与截图整理助手。图像工具使用 Python 和 Pillow，不参与手机运行。

**隐私边界**：不要把真实 Key、证书、个人备忘录、地址或脱敏前的业务日志提交到仓库。CI 中使用专门的合成数据和测试输入，不调用个人 AI 服务。实际密钥必须在手机本地填写。
