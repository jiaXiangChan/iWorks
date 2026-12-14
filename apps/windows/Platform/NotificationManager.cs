using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;

namespace IWorks.Manager.Platform;

/// <summary>
/// Windows 通知（PRD PERM-004）。使用 Windows App SDK 的 AppNotification。
/// Phase 3：需验证未打包应用的注册与通知通道，失败时不阻断主流程。
/// </summary>
public sealed class NotificationManager
{
    private bool _registered;

    public bool TryRegister()
    {
        if (_registered) return true;
        try
        {
            AppNotificationManager.Default.Register();
            _registered = true;
            return true;
        }
        catch
        {
            return false;
        }
    }

    public Task SendAsync(string title, string body)
    {
        if (!TryRegister()) return Task.CompletedTask;

        try
        {
            var notification = new AppNotificationBuilder()
                .AddText(title)
                .AddText(body)
                .BuildNotification();
            AppNotificationManager.Default.Show(notification);
        }
        catch
        {
            // 通知失败不能影响后台服务
        }
        return Task.CompletedTask;
    }
}
