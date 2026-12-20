# DynamicPeninsula（灵动半岛）v1.8.0 — iOS 12 灵动岛风格刘海

面向 iPhone 6 / iOS 12.5.7（rootful，arm64，Amethyst + Sileo）的 Theos 插件 + 独立设置 App。
源码与自动构建：`https://github.com/ZMzwzh/DynamicPeninsula`（公开仓库，GitHub Actions 出包）

## v1.8.0 新增与修复
- **通知弹出位置下移**：通知不再贴顶铺满、不再盖住状态栏——改为悬浮卡片出现在刘海正下方（`y = 半岛厚度 + 6pt`，宽 = 屏宽-20/最多 440，高 98，四角圆角 28，带投影），约 5 秒后自动收回。
- **按应用开启通知上岛（白名单）**：新偏好 `notifAllApps`（默认 YES）+ `notifApps`（bundle id 数组）。桌面 App「上岛内容」新增「允许所有应用的通知上岛」开关与「按应用开启通知上岛 ›」选择页：枚举已安装应用（LSApplicationWorkspace，含系统应用），每个应用独立开关；在列表里打开任意应用会自动切到白名单模式，只有勾选的应用通知会上岛。PreferenceLoader 同步新增 `notifAllApps` 开关。
- **上滑关闭播放软件 →“吸入刘海”**：`SBMainWorkspace` 检测到正在播放的 App 退到后台时，用歌曲封面（无封面用 App 图标）做圆角卡片从屏幕中下部飞向刘海、缩小淡出，刘海弹性回弹并闪一下高光，随后显示播放中的音乐胶囊（律动条继续跳动）。
- **修复放歌卡顿 / 闪烁 / 变小**：
  - 元数据短暂为空（切歌瞬间、个别 App 间歇性不上报标题）4 秒内保留上一首信息，不再瞬间缩回待机小刘海；
  - 封面数据暂时缺失时保留旧封面与旧 hash，不再反复触发重建；
  - 音乐胶囊 / 展开音乐面板内容变化（歌名、歌手、封面、播放状态）改为**原地更新**（不拆子视图、不做 alpha 0→1 过渡），歌词加载、切歌、播放状态推送都不再闪烁；
  - 去掉重建时把子视图 alpha 先置 0 再淡入的做法；
  - `refreshMedia` 加 0.12s 合并去抖（Darwin + NSNotification 成串通知只查一次 NowPlaying）；
  - 手电筒/Siri/录屏/静音轮询降到 0.6s，偏好兜底轮询降到 6s（Darwin 通知仍即时生效），减少播放时主线程与系统 IPC 开销；
  - 封面解码完成时直接原地刷新可见封面。
- **展开面板点封面进入正在播放的软件**：展开音乐面板后，轻点左侧专辑封面即通过 `LSApplicationWorkspace openApplicationWithBundleID:`（失败回退 `SBApplication launch`）拉起当前播放的 App，并自动收起面板；封面点击已从岛的收起手势中隔离。
- **展开时加投影**：新增独立的 `islandShadow` 阴影层（位于岛正下方、跟随同一 frame/圆角/圆角遮罩，`shadowPath` 实时更新），仅在 `expanded` 时淡入（黑色阴影，opacity 0.55，radius 20，offset (0,12)）；岛本体仍保持裁剪圆角内容。

## 保留功能（v1.7）
半岛长度（120–320pt）/ 厚度（24–48pt）可调；Siri 跑马灯（8 个流动色彩光团 + 三层旋转亮边）；手电筒打开时半岛向下伸长并无级调亮度（轮询 + AVCaptureDevice 双通道，`SBUIFlashlightController` 兜底）；空闲长按只轻微回弹不弹计时面板；锁屏小锁完整显示（锁梁描边修复）；桌面 App「应用」按钮直接写 `/var/mobile/Library/Preferences` 并 Darwin 通知即时生效；充电提示约 4 秒后自动收回不常驻；手动旋转舞台横屏无黑块并居中；录屏 3-2-1 点击停止；音乐暂停保留/切歌/歌词；静音拨片铃铛 + 震动；iOS 16 竖向音量条；多任务圆点、来电通话、低电量、系统计时器。

## 结构
- `Tweak.x` — SpringBoard 启动、`SBMainWorkspace`、`SBBulletinBannerController`、`SBUIFlashlightController`、`SBAssistantController`、`SBRingerHUDController`、`VolumeControl` hooks。
- `DIIsland.h/.m` — 界面、几何、旋转 stage、手势、多活动/圆点、Siri 流光、阴影、音量 HUD、MediaRemote/歌词/CallKit/MobileTimer/ReplayKit/手电筒/静音/锁屏/电量/通知白名单。
- `PrefsApp/` — 独立设置 App（原生界面 + 通知上岛应用选择器 + 应用按钮 + toast）。
- `layout/.../DynamicPeninsula.plist` — 注入过滤与 PreferenceLoader 设置面板。
- `.github/workflows/build.yml` — GitHub Actions（macos-latest + Theos + iPhoneOS14.5.sdk）构建 tweak 与 app 并打包 `.deb`。
