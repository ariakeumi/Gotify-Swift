# Gotify-Swift

一个基于 SwiftUI 与 AppKit 的 macOS Gotify 客户端，纯 Vide Coding。
支持实时接收消息、历史消息查看、侧边栏按应用筛选、状态栏通知面板等。

![macos-gotify](macos-gotify.png)

## 功能

- 实时 WebSocket 接收 Gotify 消息
- 首次打开或手动刷新时最多加载最近 30 条历史消息，滚动到底部时每次再加载最多 30 条
- 主界面通知列表使用 AppKit `NSTableView`，支持原生行复用、可变行高与 Markdown 内容展示
- 侧边栏按通知应用（App）筛选
- 状态栏图标与最近通知面板
- 支持删除消息、展开长消息、URL 点击跳转默认浏览器
- 支持快捷键：
  - `Cmd + R` 刷新
  - `Cmd + 1` 全部通知
  - `Cmd + 2..9` 快速切换侧边栏应用

## 运行环境

- macOS
- Xcode 15+
- Swift 5+

## 快速开始

1. 克隆仓库
2. 用 Xcode 打开 `Gotify-Swift.xcodeproj`
3. 选择目标设备（My Mac）并运行
4. 在应用设置中填写：
   - Gotify 服务器地址（如 `https://gotify.example.com`）
   - Client Token
5. 点击“保存并重连”

## 开机启动与后台运行

- 首次启动会请求是否开机自启
- 关闭主窗口后应用仍在后台运行（状态栏常驻）
- 菜单栏默认显示最近 5 条通知，可在设置中调整为 5 至 10 条
- 关闭主窗口时取消历史加载并释放列表，只保留菜单栏所需的最近通知。重新打开主窗口时从第一页加载
- 图片按实际显示尺寸和屏幕倍率解码，原始图片响应使用独立的磁盘缓存；离屏单元格释放图片与下载任务
- 完整消息排版最多缓存 48 条，历史行高单独保留；应用图标原始数据仅缓存到磁盘，关窗后只保留最近通知所需图标

## 目录结构

- `Gotify-Swift/Views`：界面
- `Gotify-Swift/ViewModels`：状态管理
- `Gotify-Swift/Services`：网络、通知、缓存等服务
- `Gotify-Swift/Models`：数据模型

## 验证

运行 `Tests/run-history-tests.sh` 验证分页、关闭窗口释放历史、重开、取消请求和失败重试。同时验证 AppKit 通知列表的 Markdown 文本、展开收起、行高、滚动位置、搜索和分页，以及 300 条历史的排版缓存上限、图片降采样、屏幕倍率、旋转和 PDF 预览。测试使用模拟网络响应，不访问实际 Gotify 服务。

## License

MIT
