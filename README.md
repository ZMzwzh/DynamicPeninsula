# DynamicPeninsula（灵动半岛）v1.6.0 — iOS 12 灵动岛风格刘海

面向 iPhone 6 / iOS 12.5.7（rootful，arm64，Amethyst + Sileo）的 Theos 插件 + 独立设置 App。
源码与自动构建：`https://github.com/ZMzwzh/DynamicPeninsula`（公开仓库，GitHub Actions 出包）

## 功能
- 待机：纯黑 13 小刘海（可切宽刘海/悬浮胶囊/无）；锁屏左侧小锁，解锁 2 秒开锁动画后回待机。
- 手势：轻点活动直接展开（录屏中=停止录制）；轻点空闲小幅弹一下；长按展开详情（空闲=快速计时面板）；上滑收起；侧滑隐藏/右向左恢复；外向滑拆多任务圆点（最多 3 活动）、拖回收回、轻点圆点展开该活动。
- 展开：满宽贴顶刘海抽屉；**手动旋转舞台**（固定竖屏窗口 + 旋转 stage），横屏居中、无黑块。
- 上岛：音乐（MediaRemote：封面 + 单色渐变律动 + 上一首/暂停/下一首 + 在线歌词 + 暂停保留 + 退出播放 App 飞入）、通知、CallKit 来电/通话、充电/低电量、系统时钟计时器 + 快速计时、录屏（ReplayKit `isRecording`，3-2-1，点击停止）、手电筒（hook `SBUIFlashlightController`，自动展开，拖动 3 档）、静音拨片（hook `SBRingerHUDController`，胶囊略变大，左铃铛右状态 + 震动）。
- 特色：Siri 跑马灯 conic 渐变边缘光环；iOS 18 风格按键按压回弹（岛内按钮 + 音量键时刘海轻弹）；音量 HUD 替换为 iOS 16 风格竖向音量胶囊。
- 设置：桌面 App「灵动半岛」（`/Applications/DynamicPeninsulaPrefs.app`，原生界面，直接读写偏好域并 Darwin 通知即时生效）+ 系统设置 → 灵动半岛（PreferenceLoader）。

## 结构
- `Tweak.x` — SpringBoard 启动、`SBMainWorkspace`、`SBBulletinBannerController`、`SBUIFlashlightController`、`SBAssistantController`、`SBRingerHUDController`、`VolumeControl` hooks。
- `DIIsland.h/.m` — 界面、几何、手动旋转 stage、手势、多活动/圆点、Siri 光环、音量 HUD、MediaRemote/歌词/CallKit/MobileTimer/ReplayKit/手电筒/静音/锁屏/电量。
- `PrefsApp/` — 独立设置 App 源码与资源（main.m、Resources/Info.plist、LaunchImage*.png、AppIcon*.png）。
- `layout/.../DynamicPeninsula.plist` — 注入过滤与 PreferenceLoader 设置面板。
- `.github/workflows/build.yml` — GitHub Actions（macos-latest + Theos + iPhoneOS14.5.sdk）同时构建 tweak 与 app 并打包 `.deb`。
