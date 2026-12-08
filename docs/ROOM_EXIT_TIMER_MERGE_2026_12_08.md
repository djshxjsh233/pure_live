# 直播间定时器合并为应用定时退出

最后更新：2026-12-08
状态：**源码已改，等待 CI 构建与真机验收**

## 1. 需求

播放界面「更多」菜单里的「定时关闭」原本只做**暂停播放 + 结束后台音频**，不退出应用。要求：

1. 删除原来的直播间播放定时器；
2. 把「设置 → 通用」里的**应用定时退出**搬进播放界面这个位置；
3. 到时**直接退出整个 App**，不再只暂停。

## 2. 改动

| 文件 | 动作 |
|---|---|
| `lib/modules/live_play/dialogs/app_exit_timer_dialog.dart` | 新增：直播间菜单用的应用退出定时器编辑器（开关 + 预设 + 自定义分钟 + 剩余时间） |
| `lib/modules/live_play/dialogs/room_timer_dialog.dart` | 删除 |
| `lib/modules/live_play/controllers/timer_controller.dart` | 删除（只服务旧房间定时） |
| `lib/modules/live_play/controllers/live_play_controller.dart` | 移除 `timerController`、`_onRoomPlaybackTimerEnded`、`updateTimerFlag/Times`、`applyRoomPlaybackTimer`；`updateUI` 去掉 `closeTimes/closeTimeFlag` |
| `lib/modules/live_play/states/ui_state.dart` | 移除 `closeTimes` / `closeTimeFlag` 字段 |
| `lib/modules/live_play/widgets/button/live_play_menu_button.dart` | 菜单第 4 项改为 `AppExitTimerDialog.show()` |
| `lib/modules/settings/pages/general_settings_page.dart` | 删除「应用定时退出」开关、「退出前等待时间」条目、`_CountdownDurationDialog`、`AnimatedTimerIcon`（图标已随对话框迁移） |
| `assets/translations/{zh,en}.json` | 删 9 个只属于旧房间定时/旧设置对话框的键；`enable_countdown_close_subtitle` 与 `asmr_sleep_timer_desc` 文案改为“到时退出应用” |
| `test/app_exit_timer_dialog_test.dart` | 新增 5 例：取消不改配置、关闭保留时长、越界拦截、预设+自定义单次提交、320×480 3 倍字号可操作 |
| `test/room_timer_dialog_test.dart` | 删除 |
| `test/general_settings_refresh_rate_dialog_layout_test.dart` | 删除倒计时编辑器用例及孤立辅助函数 |
| `test/play_quality_label_test.dart`、`test/resolutions_row_layout_test.dart` | 桩里的 `updateUI` 签名同步 |
| `tool/check_room_timer_move.py` | 新增：本地静态门禁（50 项断言） |

## 3. 行为

- 计时器归 `ExitSettingsController` 所有，**跨直播间持续**，写入 Hive（`autoShutDownTime` / `enableAutoShutDownTime`），重启后 `onInitShutDown()` 续跑。
- 到期执行 `FlutterExitApp.exitApp()`：Android 结束 Activity 并 1 秒后退出进程。
- 应用退出定时器与 ASMR 自动助眠（`LiveAudioService.configureSleepTimer`）互相独立，互不覆盖。
- 取消不改动任何配置；关闭开关时保留上次有效分钟数（输入框为空也允许关闭）。

## 4. 验证

沙箱内**没有 Flutter SDK**：官方只发 x64 Linux 归档（3.47.5 仅 `flutter_linux_3.47.5-stable.tar.xz`，x64），`qemu-x86_64` 在 PRoot 下映射地址空间即 SIGBUS（实测 `QEMU internal SIGBUS {ADRERR}`），`-R/-B` 参数均失败。因此本地跑静态门禁，Dart 分析与测试交给 CI。

```sh
python3 tool/check_room_timer_move.py     # 期望 50 PASS / 0 FAIL
```

门禁覆盖：旧符号零残留、旧文件已删、对话框只驱动 `ExitSettingsController`、菜单入口正确、通用设置已摘除、翻译键增删与 zh/en 一致、被引用键全部可解析、编辑文件括号平衡。

CI 门禁：push 到 master 会先跑 `quality`（`flutter analyze` + `flutter test`），再构建 arm64-v8a APK 并发 Release（tag `v<版本>-<构建号>-b<运行号>`）。

真机验收路径：

1. 直播间 → 更多 → 定时关闭 → 打开开关 → 选 1 分钟 → 确认；
2. 对话框重开应显示剩余时间并在走秒；
3. 到期后整个 App 退出（不是停在暂停画面）；
4. 设置 → 通用里不再出现「应用定时退出」与「退出前等待时间」；
5. 退出重进 App，若未到期应继续倒计时（Hive 持久化）。

## 5. 回滚

```sh
git revert <commit>   # 会同时触发一次构建与发布
```

回滚安全：删除的 `TimerController` 只被 `LivePlayController` 引用，`closeTimes/closeTimeFlag` 只被 `RoomTimerDialog` 与设置页读取；`ExitSettingsController` 未改动。
