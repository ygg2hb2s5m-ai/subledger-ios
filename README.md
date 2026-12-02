# 订阅账本 · SubLedger

订阅账本 1.9.0 在 iPhone、iPad、Mac 和 Windows 上离线管理 App Store、网站和其他渠道的订阅。首页按原币种查看实际支出、预计扣费和月均成本。

- 在「订阅卡片」添加和搜索订阅，可选择紧凑、标准或舒展的堆叠密度。点开卡片查看详情、费用分析、支付历史与生命周期，关闭时返回原来的浏览位置。卡片主题独立于订阅分类。
- 在新增、编辑或卡片的更多菜单打开「卡片外观」，从内置图库或本机图片选择背景。先预览，再保存裁剪、色彩和文字对比。确认删除且账本成功保存后，播放基于真实卡面的碎纸效果。短暂的撤销和「最近删除」均可恢复卡片。归档使用独立动效。
- 在自定义排序下拖动卡片可预览排列，放下后保存顺序。也可在卡片菜单或使用辅助操作上移、下移。归档后的预算、日历和提醒仍按订阅本身计算。单独暂停追踪可停发提醒，保留扣费预测和历史。
- 展开卡片可分别查看订阅阶段、续费方式、账单状态、服务权益、时间预警及账本追踪。权益可以由用户确认，也可以按已填日期推算，界面会标示确认程度。记录关闭自动续费后，已知权益期限和已记录的付款仍保留。
- 按预计扣费日期核对单笔账单，例如记录扣款失败、重试日期、跳过或作废。只有手动录入的付款和退款会进入实际支出。生命周期记录保留相关状态和资料的变更。
- 手动记录付款和退款，可在「支付记录」中查看或更正金额、日期和原币种。删除订阅后，已记录的付款和退款仍保留。
- 可记录套餐名称、支付方式名称和订阅开始日期，并按实际情况设置续费方式。预计支出按订阅日期、周期、续费方式及已核对的账单计算。
- 从常用服务模板开始，或直接录入名称、价格、货币、扣费周期、试用日期、备注和管理链接。支持每两周和每半年扣费，支持复制已有记录，同名同币种的订阅会在保存前提示。
- 在续费日历跳到指定月份，或查看整月日程。按币种、预计扣费或试用到期筛选，点选事件打开对应订阅。
- 在总览查看月均与年均支出、未来 7／14／30／90 天的预计扣费、本月分类支出、预算剩余，以及未来 30 天结束的试用。不同货币分别统计。
- 按币种、试用或仅一次扣费筛选订阅，并按续费日期、名称或同币种金额排序。搜索也会匹配备注、分类、周期、状态、币种和服务商链接。
- 可在扣费当天或提前 1 至 30 天提醒。Apple 设备可发送本地通知并隐藏通知详情，Windows 在打开的应用页面中显示提醒。
- 在系统订阅页管理 App Store 订阅，或前往相应服务商管理其他渠道的订阅。
- 在设置导出未来 90 天的预计扣费和试用到期，可选 iCalendar 或 CSV。日历文件是导出当时的快照，账本变更后可重新导出。
- 通过 JSON 备份及恢复订阅。导入前可比较两份账本的记录数量，并查看备份的状态和币种分布。导入后可在账本再次修改前撤销。文件无法读取时，可以先保存原始文件以便排查。
- 在「数据与备份」查看本机完整性、手动快照和每日首次打开时生成的快照。可保留最近 7、15、30 或 90 个版本。外部备份可使用独立密码加密。删除的订阅卡片可在 30 天内恢复。
- 在「续费日历」打开「预计账单」查看历史和未来账单。概览中的「待办中心」汇总试用结束、支付异常、待核对、预算及备份问题，可稍后处理、忽略或调整生成规则。

订阅记录由用户录入或通过账本备份导入。实际扣款、变更及取消由 Apple 或相应服务商处理。Apple 的交易接口以调用方应用的内购为范围。 [Apple 订阅管理](https://support.apple.com/zh-cn/118428) · [StoreKit 交易接口](https://developer.apple.com/documentation/storekit/transaction)

## 在 Windows 上运行

1. 打开仓库的 Windows 工作流，进入最近一次成功的运行，在 **Artifacts** 下载与你电脑系统类型对应的 ZIP。Intel 和 AMD 电脑通常选 `SubLedger-Windows-x64.zip`，Windows ARM 电脑选 `SubLedger-Windows-arm64.zip`。 [Windows 构建下载](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/windows.yml)
2. 解压后双击 `SubLedger.exe`。程序会在默认浏览器打开运行于本机的账本。用完后可在应用设置中选择「退出程序」。

升级时先退出正在运行的旧版本，再解压并打开新包里的 `SubLedger.exe`。新版本会读取原有本机账本。

账本保存在 `%LOCALAPPDATA%\SubLedger\ledger.json`。在应用内导出 JSON 备份，可手动迁移至另一台 Windows 电脑、iPhone 或 iPad。

1.9.0 可读取 v1–v5 账本，保存与导出使用 v5。备份包含主题、本地卡面图片、排序、支付历史、账单核对、生命周期、最近删除和待办规则。全局显示及动效偏好按设备保存。可以选择将加密备份导出到另一台设备或移动硬盘。

Windows 版可以在项目的 `Windows/` 目录用 Go 构建。`go test ./...` 运行测试，`go build -trimpath -o SubLedger.exe .` 生成程序。

## 在 Xcode 中运行

1. 在 macOS 上打开 `SubLedger.xcodeproj`，选择 `SubLedger` scheme。
2. 选择 iPhone 或 iPad 模拟器，按 `⌘R`。在真机上运行前，在 `Signing & Capabilities` 中选择有权限的开发团队，使用该团队注册的 Bundle ID。

项目的最低部署版本为 iOS / iPadOS 14.0。可用 Xcode 15.4 在 iOS / iPadOS 14 真机验证。当前工具链的模拟器可验证新系统上的启动和布局。发行工具链、签名和旧系统的上架要求详见 [App Store 上架资料](Docs/AppStore.md)。 [Xcode 支持范围](https://developer.apple.com/xcode/system-requirements/)

## 验证构建

在 macOS 13 或更新版本上，可以选择 `SubLedgerMac` scheme 构建并运行原生 Mac 版。宽窗口可同时打开侧边栏、卡片区和详情检查器。使用 `⌘1` 至 `⌘5` 切换页面，使用 `⇧⌘N` 新增订阅。

```sh
swiftc -swift-version 5 SubLedger/Models.swift SubLedger/LedgerActions.swift SubLedger/LedgerData.swift tests/CoreTests.swift \
  -o /tmp/subledger-core-tests
/tmp/subledger-core-tests
```

GitHub Actions 运行核心逻辑测试，构建通用模拟器应用和未签名的归档，并检查归档的最低系统版本和设备类型。iPhone、iPad 和 Mac 使用样例账本验证财务首页、卡片、订阅详情和生命周期页面。Windows 工作流测试启动、账本保存、导出和恢复，再打包便携版。带签名的 TestFlight 和 App Store 构建通过 App Store Connect 管理。

[隐私政策](Docs/privacy.html) · [使用帮助](Docs/support.html)

后续阶段见 [开发路线图](Docs/Roadmap.md)。
