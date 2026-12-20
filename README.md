# DynamicPeninsula（灵动半岛）v2.0.0 — iOS 12 灵动岛风格刘海

面向 iPhone 6 / iOS 12.5.7（rootful，arm64，Amethyst + Sileo）的 Theos 插件 + 独立设置 App。
源码与自动构建：`https://github.com/ZMzwzh/DynamicPeninsula`（公开仓库，GitHub Actions 出包）

## v2.1.0 改动（横屏适配）
- **横屏检测**：`beginGeneratingDeviceOrientationNotifications` 开启设备方向通知；`currentInterfaceOrientation` 同时参考 `statusBarOrientation` 与 `UIDevice.orientation`（SpringBoard 进程里状态栏方向可能恒为竖屏，设备方向任一为横屏即进入横屏状态），`orientationChanged` 通知 + 每 3 秒 tick 兜底检测。
- **横屏状态下的显示**：`stage` 不再旋转/交换尺寸，始终保持物理屏幕坐标（375×667）→ 岛本体固定在物理顶部中央，横屏时自然成为贴在侧边（原位置）竖着的一条半岛，锁屏、活动胶囊、展开面板、手电筒面板、Siri 光环都随物理位置显示；不再出现 v1.x 横屏被搬到横屏顶部中间的情况。
- **横屏正向 UI**：App 资源库在横屏时按 667×375 逻辑尺寸、绕物理屏幕中心旋转 ±90° 显示（`baseTransform`，显示/关闭/打开 App 动画都围绕该旋转合成，保持正向可读）；iOS 18 音量条在横屏逻辑坐标中放到左侧 16pt、垂直居中再旋转回物理坐标；倒置竖屏同样处理。
- 非横屏/横屏切换时自动 `renderAnimated:YES` 重排，热区与资源库同步更新。

## v2.0.0 改动
1. **暂停后关闭音乐 App 自动清除暂停胶囊**：`SBMainWorkspace` hook 新增「回到前台」与「进程结束」通知；暂停状态下离开音乐 App 1.2 秒仍未恢复播放/未回到 App → `clearMusicState`（并抑制这条旧歌的暂停元数据重新出现，除非重新播放或重新打开音乐 App）。
2. **手电筒检测加强**：启动时 `dlopen` SpringBoardUI 并用 runtime `method_setImplementation` 再挂一遍 `SBUIFlashlightController` 的 `_turnPowerOn/_turnPowerOff/setLevel:/turnFlashlightOnForReason:/turnFlashlightOffForReason:`（不再依赖 Logos 加载时机）；轮询 `level`（方法或 KVC）、`_flashlight`(AVFlashlight) `flashlightLevel`、独立 `AVFlashlight`、`AVCaptureDevice` 四路来源；调光优先私有 `_setFlashlightLevel:` 连续无级。检测到打开即竖直展开手电筒面板。诊断数据每 3 秒写入 `/var/mobile/Library/Caches/DynamicPeninsula/diag.plist`，可在「可上岛内容」页查看。
3. **低电量模式提示**：同时监听 `NSProcessInfoPowerStateDidChangeNotification`、Darwin `com.apple.system.lowpowermode`（`notify_register_dispatch` + `notify_get_state` 兜底）与 `NSProcessInfo.lowPowerModeEnabled`；开启/关闭弹出提示胶囊。电量 20% 进出提示保留。
4. **App 资源库（桌面最右页继续左滑打开）**：运行时找到主屏幕 `SBIconScrollView` 并添加同时识别的 `UIPanGestureRecognizer`；仅当手势开始时已在最后一页（`contentOffset.x ≥ maxX − 8`）且继续向左滑 >55pt 时打开资源库（与负一屏左右呼应）；保留右边缘热区作为备用入口。App 资源库内右滑关闭、点 App 图标放大淡出并打开。
5. **桌面删除 App 二选一**：改为 hook SpringBoardUI 的 `_SBAlertController -addAction:`（iOS 10+ 删除确认弹框路径，已移除 v1.9 无效的 `SBAlertItemsController` 拦截）；检测到 `alertItem` 为 `SBDeleteIconAlertItem` 时追加「从主屏幕移除（保留在 App 资源库）」UIAlertAction，调用 `SBIconController removeIcon:compactFolder:` 系列回退，与系统「删除 App」「取消」并列。
6. **设置页新增「查看所有可上岛内容」**：桌面 App 新增 `DPCapabilitiesViewController`：① 全部可上岛功能一览（21 项，含每项当前 已开启/已关闭 状态与说明）；② 按应用通知上岛当前名单（白名单模式列出已选应用与真实图标）；③ 实时检测（手电筒检测明细、低电量模式、录屏、音乐状态，每 3 秒刷新）。
7. **通知上岛应用选择器显示真实图标**：插件收到 `com.qwenwork.dynamicpeninsula.dumpicons` 后用 `_applicationIconImageForBundleIdentifier:format:scale:` 导出所有已安装 App 图标 PNG 到 `/var/mobile/Library/Caches/DynamicPeninsula/Icons/<bid>.png`，完成后 `notify_post ...iconsready`；桌面 App 选择页用真实图标（46pt 圆角缩略图），未导出前回退彩色首字母块并自动刷新。
8. **Siri 跑马灯重做（低开销渐变）**：去掉 8 个径向光团与 3 层亮边共 11 个图层；改为 4 个静态 conic 环（柔光宽环 A/B + 亮线细环 A/B）：旋转仅动 transform、A/B 两套错位色卡 opacity 交叉淡化 2.4s，实现整圈颜色在青→蓝→紫→粉→橙→琥珀→薄荷间流动渐变；GPU 合成、不重绘渐变。
9. **音量条重做（iOS 18 风格）**：56×206pt 圆角 28 半透明深色竖向胶囊，位于屏幕左侧 16pt、垂直居中（跟随横竖屏 stage 重新布局）；内部白色圆角填充条自底部向上生长（0.32s 弹簧），底部居中 18pt 小喇叭图标（静音时变灰）；出现 0.86→1 弹性放大淡入，1.5 秒后缩小淡出。
10. **iOS 18 风格桌面图标按压动画**：runtime hook `SBIconView` 的 `touchesBegan/Ended/Cancelled`（仅替换 SBIconView 自身方法，避免误改 UIView）：按下 0.14s 缩到 0.88，松手 0.46s 弹簧 0.90→1.06→0.98→1.0 回弹；纯图层动画不改 model transform。开关 `iconPress`。
11. **锁屏刘海更明显变长**：锁屏待机宽度增量从 26pt 提升到 **64pt**（162→226），弹簧动画伸长/缩短；解锁开锁动画 1.6 秒结束后小锁消失并恢复原长。

## 已核对（构建产物）
- CI：首次失败仅为旧声明 `siriEdgePathInBounds:inset:radius:` 未实现，删除后 run 50597167256 构建成功。
- 解包校验：`DynamicPeninsula.dylib` 333,296 字节（arm64 Mach-O dylib，带 `LC_CODE_SIGNATURE`，最低 iOS 12.0），含 `com.apple.system.lowpowermode` / `dumpicons` / `iconsready` / `dpIconPress` / `decorateDeleteAlertController` / `handleAppTerminated` / `_SBAlertController` 等；`DynamicPeninsulaPrefs` 108,560 字节（含 `iconPress`、「查看所有可上岛内容」「可上岛内容」「手电筒检测」）；PreferenceLoader plist 3,956 字节（含 `iconPress`/`appLibrary`/`deletePrompt`/`notifAllApps`）；control Version 2.0.0。
- **未上机实测**：以上仅为编译、签名与包结构/字符串校验。若某项真机行为仍不符，请打开桌面 App →「查看所有可上岛内容」→ 最下方「实时检测」看手电筒/低电量模式等状态并把显示内容告诉我。

## 安装
Filza 安装 `com.qwenwork.dynamicpeninsula_2.0.0_iphoneos-arm.deb` 覆盖旧版 → 自动注销 SpringBoard → 桌面出现「灵动半岛」图标（若暂未出现再注销一次）。
