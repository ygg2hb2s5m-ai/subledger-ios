# 订阅账本 App Store 上架资料

## 商店文案（简体中文）

| 字段 | 内容 |
| --- | --- |
| 名称 | 订阅账本 |
| 平台 | iPhone、iPad、Mac |
| 副标题 | 续费提醒与订阅支出管理 |
| 类别 | 财务 |
| 关键词 | 续费提醒,账单管理,试用到期,扣费周期,每月预算,会员管理,支出统计 |
| 版本 | 1.10.6 |

把 App Store、网站和其他渠道的订阅放进一本账。首页按币种展示已记录的实际支出与预计扣费。打开订阅卡片可查看价格、套餐和续费日期。

- 在日历按实际发生日期记录付款和退款，并查看按原币种保存的历史。删除一张订阅卡片后，该订阅的付款和退款记录仍保留。
- 添加、搜索和编辑卡片，拖动调整顺序，或把卡片移到归档。归档后的订阅仍按自身状态参与预算、日历和提醒。
- 分开管理订阅阶段、续费方式、账单状态和服务权益。区分用户确认的权益与日期推算，单独暂停追踪时可停发相关提醒。
- 按预计扣费日期核对单笔账单，记录扣款失败、重试、跳过或作废。可查看生命周期历史中的状态、价格和套餐变更。
- 从常用服务模板或已有记录开始录入。可填写套餐、支付方式名称、开始日期、原始币种并设置自动续费，按分类和状态查找。
- 在续费日历按币种、预计扣费或试用到期筛选。可跳到指定月份并查看整月日程。
- 提前收到续费和试用到期提醒，按计划处理订阅。
- 按货币查看本月分类支出、预算余额，以及未来 7、14、30 或 90 天的预计扣费。
- 可由账本跳转到 Apple 或服务商的订阅管理页面办理变更。
- 把未来 90 天的预计扣费和试用到期导出到日历或表格。恢复 JSON 备份前可核对记录摘要，并在修改账本前撤销最近一次导入。

账本资料保存在设备上，打开即可使用。

## App Review 备注

> SubLedger is an offline ledger for user-entered subscriptions. The home screen shows recorded spending and estimated charges by currency. Open the cards screen (订阅卡片), choose Add Subscription (添加订阅), enter a name and price, and select a billing date. Open Calendar (日历) and choose a date to record a payment or refund. To review the service stage, renewal mode, access and billing status, open a card and choose View and Manage (查看与管理) under Lifecycle History (生命周期记录). Payment totals are based on transactions entered by the user. Status and access estimates come from ledger dates and user entries. Purchases and cancellations are handled by the provider. The archive (归档) lets you restore archived cards. Settings (设置) provides device-only notifications, per-currency budgets, JSON backup and restore, and a link to Apple's subscription management interface. The native Mac app provides the same workflows in a layout designed for desktop windows.

## 部署目标与上架要求

`SubLedger` 面向 iPhone 和 iPad，源码部署目标为 iOS / iPadOS 14.0。`SubLedgerMac` 是原生 Mac 目标，部署目标为 macOS 13.0，支持 Apple 芯片和 Intel 机型。

App Store Connect 对新上传的 iOS / iPadOS 构建要求使用 Xcode 26 或更新的版本和 iOS / iPadOS 26 或更新的 SDK，服务端最低部署版本为 iOS 13。Apple 公布的 Xcode 26 和 27 的正式支持范围从 iOS / iPadOS 15 开始。以 Apple 签名构建验证和 14.0 真机安装结果确认该版本的实际覆盖范围。 [SDK 要求](https://developer.apple.com/news/upcoming-requirements/?id=04282026a) · [部署目标要求](https://developer.apple.com/news/upcoming-requirements/?id=0992026a) · [Xcode 支持范围](https://developer.apple.com/xcode/system-requirements/)

Apple 已公布 2027 年 4 月起的新要求。届时上传的新构建须使用 iOS / iPadOS 27 或更新的 SDK，并以 iOS 15 或更新版本为最低部署目标。 [Apple 提交指南](https://developer.apple.com/app-store/submitting/)

## 签名、验证与提审

1. 使用加入 Apple Developer Program 的团队，在 Apple 开发者后台注册唯一 Bundle ID。在 Xcode 的 `Signing & Capabilities` 为两个目标选择同一 Team 和 Bundle ID，开启自动签名。在 App Store Connect 创建 iOS 应用记录，然后在该记录中添加 macOS 平台。 [添加新 App](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app) · [添加平台](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-platforms/)
2. 用 Xcode 15.4 在 iOS / iPadOS 14 真机验证源码目标的基本流程。若需要在模拟器中检查精确的 14.0 运行时，可使用配有相应运行时的 macOS Ventura 与 Xcode 14.3.1。分别检查 iPhone 和 iPad，覆盖首次启动、添加和编辑、排序、归档或暂停追踪、关闭自动续费后的权益显示、按日期复核单笔账单、记录付款和退款、预算及 v1 / v2 / v3 备份恢复。确认删除订阅后仍可查看支付历史。iPad 还应验证横竖屏和分屏。 [Xcode 支持范围](https://developer.apple.com/xcode/system-requirements/)
3. 在 macOS 13 和较新系统上验证 Mac 版。检查窄窗口和宽窗口布局、键盘操作、通知权限、日历记账和 JSON 导入导出。有条件时分别在 Apple 芯片和 Intel 机型上运行签名构建。
4. 在符合提交要求的 Xcode 中用 `Product → Archive` 分别归档 `SubLedger` 的通用 iOS 真机构建和 `SubLedgerMac` 的 macOS 构建。在 Organizer 校验两个签名归档，再分发至 App Store Connect。构建处理后按平台核对最低系统版本与设备范围，再向内部测试员发放 TestFlight 版本。 [上传构建](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds) · [查看构建元数据](https://developer.apple.com/help/app-store-connect/manage-builds/view-builds-and-metadata)
5. 在隐私标签中确认最终构建的实际数据行为。账本只在设备上处理订阅数据并且没有遥测，按照 Apple 的定义，这对应「未收集数据」。填写年龄分级、出口合规与审核联系人。 [App 隐私详情](https://developer.apple.com/app-store/app-privacy-details/)
6. 将 `privacy.html`、`support.html` 和 `support.css` 发布到免登录的公开 HTTPS 站点。为支持页添加发行方真实客服邮箱或联系表单，再将正式隐私政策和支持 URL 填入 App Store Connect。 [App Review 指南](https://developer.apple.com/app-store/review/guidelines/) · [App Store 页面字段](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/)
7. 分别添加从真实应用界面截取的 iPhone、iPad 和 Mac 截图。Apple 当前要求至少一张中等尺寸灵动岛 iPhone 截图（如 iPhone 17 Pro，竖屏 1206 × 2622）以及一张 13 英寸 iPad 截图。Mac 截图使用 16:10 比例，例如 2560 × 1600。使用示例记录展示财务首页、订阅卡片、生命周期详情和续费日历。 [截图规格](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
8. 按平台选择通过测试的构建并提交审核，通过审核后按 App Store Connect 中设定的发布方式发布。 [提交审核](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/)
