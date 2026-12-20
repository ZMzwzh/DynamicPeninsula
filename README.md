# DynamicPeninsula（灵动半岛）v1.7.0 — iOS 12 灵动岛风格刘海

面向 iPhone 6 / iOS 12.5.7（rootful，arm64，Amethyst + Sileo）的 Theos 插件 + 独立设置 App。
源码与自动构建：`https://github.com/ZMzwzh/DynamicPeninsula`（公开仓库，GitHub Actions 出包）

## v1.7.0 修复与新增
- **修复放歌时缩水 / 位置错乱**：以前“弹出、飞入、轻弹”直接改 `island.transform`，与布局的 `frame` 赋值混用（UIKit 在非单位矩阵下算错 bounds），放歌/切歌时灵动岛会缩水、偏移。现在所有弹跳/飞入/脉冲都改为纯图层 `CAKeyframeAnimation`（`transform.scale`），模型 `transform` 永远保持 identity，布局只由 `renderAnimated:` 一处写 `frame`。
- **全新 Siri 跑马灯特效**：8 个彩色径向光团（青/蓝/靛/紫/粉/珊瑚/琥珀/薄荷）沿屏幕四周圆角路径流动，速度/相位/缩放/明暗各不相同，叠加三层旋转 conic 渐变亮边（清晰亮线 3.4pt + 内层柔光 16pt + 外层泛光 34pt）与呼吸；唤出 Siri 时弹簧淡入，收起后淡出。纯 CoreAnimation，耗用 GPU 合成。
- **桌面 App 新增「应用」**：右上角「应用」+ 页面底部「应用设置」大按钮；修改先暂存，点应用后直接写入 `/var/mobile/Library/Preferences/com.qwenwork.dynamicpeninsula.plist` 并 `notify_post` 通知 SpringBoard 立即重载（不再只写 App 沙盒内的 CFPreferences 导致不生效）。离开 App 时若有未应用修改会自动应用；插件改为直接读该 plist，秒级生效、无需注销。
- **手电筒重做**：打开手电筒（锁屏按钮/控制中心均可）时半岛自动向下伸长成 300×152 的竖向面板（顶部手电筒图标 + 百分比，中间粗滑条 + 圆形滑块，底部提示），在面板任意位置左右/上下拖动即可调亮度，关闭手电筒自动收回；面板期间不自动收起。状态检测改为每 0.3 秒轮询 `SBUIFlashlightController isOn/level` + `AVCaptureDevice torchActive/torchLevel`，不再依赖 hook 是否命中；调光优先 `AVCaptureDevice setTorchModeOnWithLevel:` 无级调光，失败回退 `SBUIFlashlightController setLevel:`。
- **空闲长按不再弹出倒计时面板**：空闲长按只给轻微回弹反馈；有活动（音乐/计时/录屏/通话等）时轻点或长按仍可展开详情。
- **半岛大小、长度可调**：新增 `islandLength`（120–320pt，空闲半岛宽度，活动胶囊按比例缩放）与 `islandHeight`（24–48pt，厚度/圆角），桌面 App 与「设置 → 灵动半岛」均可拖动调整，实时生效。
- **修复锁屏小锁只显示下半部分**：锁梁（shackle）描边前漏了 `[c setStroke]`，黑底上画黑线导致上半截隐形；已修复并略放大（16×20，随厚度自适应）。
- **充电提示不再常驻**：插上电源后刘海短暂显示充电提示约 4 秒，随后自动收回待机；充电不再作为常驻活动（低电量 ≤20% 提示保留）。

## 保留功能（v1.6）
纯黑 13 小刘海待机（可切宽刘海/悬浮胶囊/无）；iOS 18 风格按键按压回弹；手动旋转舞台（横屏无黑块并居中）；音乐（封面 + 单色渐变律动 + 上一首/暂停/下一首 + 在线歌词 + 暂停保留 + 退出 App 飞入）、通知、CallKit 来电/通话、低电量、系统时钟计时器、录屏（3-2-1 倒计时，点击停止）、静音拨片（铃铛 + 震动，隐藏原 HUD）、音量 HUD 替换为 iOS 16 竖向音量条；锁屏左侧小锁与开锁动画。

## 结构
- `Tweak.x` — SpringBoard 启动、`SBMainWorkspace`、`SBBulletinBannerController`、`SBUIFlashlightController`（`_turnPowerOn`/`_turnPowerOff`/`setLevel:`）、`SBAssistantController`、`SBRingerHUDController`、`VolumeControl` hooks。
- `DIIsland.h/.m` — 界面、几何、手动旋转 stage、手势、多活动/圆点、Siri 流光、音量 HUD、MediaRemote/歌词/CallKit/MobileTimer/ReplayKit/手电筒/静音/锁屏/电量。
- `PrefsApp/` — 独立设置 App（原生界面 + 应用按钮 + 未应用提示 + toast）。
- `layout/.../DynamicPeninsula.plist` — 注入过滤与 PreferenceLoader 设置面板。
- `.github/workflows/build.yml` — GitHub Actions（macos-latest + Theos + iPhoneOS14.5.sdk）构建 tweak 与 app 并打包 `.deb`。
