namespace IWorks.Manager.Platform;

/// <summary>
/// 系统托盘（PRD 4.5）。WinUI 3 没有原生托盘 API，Phase 3 需在两种方案中择一：
/// 1) H.NotifyIcon（NuGet，封装 Shell_NotifyIcon，维护活跃）；
/// 2) 直接 P/Invoke Shell_NotifyIcon + 原生菜单。
///
/// 在那之前提供空实现，避免用「假图标」占位掩盖未完成状态。
/// </summary>
public sealed class TrayManager
{
    public bool IsSupported => false;

    public void Show()
    {
        // Phase 3：创建托盘图标与菜单（打开工作台 / 重启 / 设置 / 日志 / 退出）
    }

    public void Hide()
    {
        // Phase 3：移除托盘图标
    }
}
