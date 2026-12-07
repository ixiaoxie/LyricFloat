# 浮光歌词 Implementation Plan

**Goal:** 在当前 Mac 编译并运行 Apple Music 悬浮同步歌词应用。
**Architecture:** 无依赖 Swift 包。LyricCore 负责解析和同步；AppKit 负责面板；MusicBridge 和 LyricsService 负责外部边界。
**Tech Stack:** Swift 5 language mode, Foundation, AppKit, 可执行 Swift 断言测试, macOS 13+。
**Spec:** design.md

## Global Constraints
- 原生 macOS；不接触账号或修改现有音乐库。
- 自动匹配公开歌词失败时提供清楚状态和 LRC 导入。
- 演示与真实同步明确区分。

## Review Focus
- 多时间标签、offset、中文双语行不能造成错误切句。
- 暂停、后退、断开 Music 不能继续伪同步。
- 旧请求不能覆盖新歌曲。
- 不自动接受明显不同歌手或现场版本。
- 权限被拒、网络失败、空歌词要可恢复。

## Task 1: Core
- [x] 写 LRC、同步时钟和匹配测试；先运行见红（20 断言中 12 失败）。
- [x] 实现 LyricDocument.parse、lineIndex、PlaybackSample.projected、TrackMatcher.score。
- [x] 核心测试全部通过（23 断言）。CLT 缺少 XCTest，改为独立可执行断言。

## Task 2: Integration and UI
- [x] MusicBridge 异步读取 JSON，限定超时，区分关闭/无曲目/权限拒绝。
- [x] LyricsService 匹配、缓存、网络回退，支持本地 LRC。
- [x] AppKit 双行悬浮面板及菜单，保存设置，防止异步串歌。
- [x] 编译并用实际 API 数据检查外部边界。

## Task 3: Delivery
- [x] 打包有 Automation 用途声明的本地签名 .app。
- [x] 核心测试、发行构建、应用自检和独立代码审查。
- [x] 启动应用，实际 Apple Music 联调；环境阻塞已解除，2026-10-04 实测播放、暂停、跳转、自动切歌和中文悬浮显示通过。
- [x] 提供中文使用说明、源码和验证记录。

## 0.4 追加计划与执行
- [x] 独立两扇面板、独立持久开关、右键入口和旧设置迁移。
- [x] 缩窄刘海并移除歌名，保留封面和播放动画。
- [x] 本地封面取主色、可读性提亮与无图回退。
- [x] 全屏歌词行隐藏／恢复，固定屏幕选择、同进程对话框处理。
- [x] 进度条真实提交与换歌保护，外观设置实时更新。
- [x] 71 项核心断言、发行构建、更新技术文档。
- [x] 最新安装版本的最终 UI 与交付一致性验收。
- [x] 用户追加长句左滚，实测首尾文字与无省略号绘制。
