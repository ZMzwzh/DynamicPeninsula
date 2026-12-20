# DynamicPeninsula（灵动半岛）v1.9.0 — iOS 12 灵动岛风格刘海

面向 iPhone 6 / iOS 12.5.7（rootful，arm64，Amethyst + Sileo）的 Theos 插件 + 独立设置 App。
源码与自动构建：`https://github.com/ZMzwzh/DynamicPeninsula`（公开仓库，GitHub Actions 出包）

## v1.9.0 新增与修复
- **锁屏刘海变长 + 小锁动画**：锁屏时待机刘海宽度 +26pt（`frameForActivity` 在 `deviceLocked / lockAnimOpen` 时加宽，由 `renderAnimated` 的弹簧动画完成伸长/缩短）；小锁带“从上方落下 + 弹性放大 + 淡入”弹出动画；解锁时切换开锁图标并播放“上跳 + 放大回弹 + 旋转”开锁动画，约 2 秒动画结束后小锁消失、刘海缩短回原长。
- **App 资源库（右边缘左滑打开）**：`DPAppLibraryView` 全屏覆盖层——模糊暗色背景（UIVisualEffectView Dark + 暗色遮罩）、大标题「App 资源库」与「完成」、搜索框（实时过滤）、双列瀑布流分类卡片（每张卡 3×3 迷你图标 + 分类名 + 超出显示 `+N`；按 `LSApplicationCategoryType` 归类并排序）、点卡片滑入分类详情页（返回按钮/右滑返回）、点 App 图标播放“图标放大铺满 + 资源库淡出”动画后打开 App、卡片与图标按压均有 iOS 18 风格回弹。进入动画为背景淡入 + 整体轻微缩放 + 卡片依次弹出。右上角「完成」、任意处右滑或打开 App 均可关闭；支持横竖屏重新布局。触发区为屏幕右边缘 28pt 透明热区（`UIScreenEdgePanGestureRecognizer`），开关 `appLibrary`。
- **桌面删除 App 三选一**：hook `SBAlertItemsController -activateAlertItem:`，遇到 `SBDeleteIconAlertItem` 类弹框时接管，弹出「删除“XXX”？—— 从主屏幕移除（保留在 App 资源库）/ 删除 App / 取消」。从主屏幕移除走 `SBIconController removeIcon:compactFolder:`（回退 `removeIcon:` / `SBIconModel removeIcon:` / `removeIconForIdentifier:`）；删除 App 走 `LSApplicationWorkspace uninstallApplication:withOptions:`（回退 `uninstallApplication:completionHandler:` / `SBIconController uninstallIcon:animate:`）。开关 `deletePrompt`。
- **手电筒检测重写（根因修复）**：查阅 iOS 12.1.2 `SBUIFlashlightController` 头文件确认该版本**没有 `isOn`**，只有 `level`（0=关，1/2/3=低/中/高）与私有 `_setFlashlightLevel:(float)`。`readFlashlightOn:fraction:` 综合三路来源：① `SBUIFlashlightController level` + KVC 取 `_flashlight`（AVFlashlight）的 `flashlightLevel` 连续亮度；② 独立 `AVFlashlight`；③ `AVCaptureDevice torchActive/torchLevel` 兜底。每 0.3s 轮询 + hooks（`_turnPowerOn`/`_turnPowerOff`/`setLevel:`/`turnFlashlightOnForReason:`/`turnFlashlightOffForReason:`）。检测到打开即竖直展开手电筒面板（300×152）可拖动调亮度；调光优先 `_setFlashlightLevel:` 连续无级，其次 `AVFlashlight setFlashlightLevel:error:`/`setFlashlightLevel:`，再退离散 `setLevel:`（1–3，不再误用 0=关闭）与 AVCaptureDevice。
- **低电量模式 / 低电量提示**：新增 `DPActivityNotice` 临时提示胶囊（图标 + 文字，自动到期）。监听 `NSProcessInfoPowerStateDidChangeNotification` + 轮询 `lowPowerModeEnabled`：开启提示「低电量模式已开启」（黄色闪电），关闭提示「低电量模式已关闭」（绿色）；电量跌破 20% 提示「电量低于 20%，请及时充电」，回升提示「电量已恢复正常」。
- **录屏检测加强与倒计时同步**：ReplayKit 在 SpringBoard 中延迟加载，改为拿到 `RPScreenRecorder` 后用 runtime 动态替换 IMP，hook `startRecordingWithMicrophoneEnabled:windowToRecord:systemRecording:handler:`、`startRecordingWithHandler:`、`startRecordingWithMicrophoneEnabled:handler:`、`startRecordingWithMicrophoneEnabled:cameraEnabled:streamingEnabled:captureEnabled:handler:` 以及全部 stop 方法。收到开始录屏请求（系统 3-2-1 倒计时开始）时岛上同步开始倒计时；`isRecording` 真变 YES 时把计时起点对齐此刻即 00:00 开始计时；未捕获到 start 时直接从 00:00 开始（不再补一个滞后的倒计时）。录屏胶囊轻点改为展开面板（含「停止录制」按钮），在面板里点按钮结束；轮询每 0.3s 一次并兼顾 `RPSystemRecordingIndicatorWindow`。
- **通知位置彻底修复**：灵动半岛接管的通知（全开或白名单命中）不再调用系统横幅的 `%orig`，系统顶部横幅被抑制，只在刘海下方显示悬浮卡片（y = 半岛厚度 + 6pt，带阴影，点卡片打开对应 App，5 秒收回）；未被接管的系统横幅在 `observer:addBulletin:forFeed:playLightsAndSirens:withReply:` 之后以及每次 tick（1.2s）调用 `repositionSystemBanners`，运行时查找类名/根控制器名含 “Banner” 的系统横幅窗口并把其根视图整体下移 `半岛厚度 + 6pt`。

## 保留功能（v1.8）
通知悬浮卡片与按应用白名单（`notifAllApps` / `notifApps` + 桌面 App 选择器）、音乐封面“吸入刘海”动画、原地更新修复放歌闪烁/变小/卡顿、展开面板点封面进播放软件、展开阴影、Siri 跑马灯（8 光团 + 三层亮边）、半岛长度/厚度可调、空闲长按不弹计时面板、充电提示约 4 秒收回、桌面 App「应用」按钮直接写全局 plist、手动旋转舞台横屏无黑块等。

## 结构
- `Tweak.x` — `SpringBoard`、`SBMainWorkspace`、`SBBulletinBannerController`（接管/下移）、`SBAlertItemsController`（删除三选一）、`SBUIFlashlightController`、`SBAssistantController`、`SBRingerHUDController`、`VolumeControl` hooks。
- `DIIsland.h/.m` — 主界面、几何、旋转 stage、手势、活动/圆点、Siri 流光、阴影、音量 HUD、MediaRemote/歌词/CallKit/MobileTimer/ReplayKit（runtime 动态 hook）/手电筒/静音/锁屏/电量/低电量模式提示/通知白名单/App 资源库/删除弹框。
- `PrefsApp/` — 独立设置 App。
- `layout/.../DynamicPeninsula.plist` — 注入过滤与 PreferenceLoader 设置面板。
- `.github/workflows/build.yml` — GitHub Actions 构建并打包 `.deb`。
