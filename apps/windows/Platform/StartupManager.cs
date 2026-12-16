using Microsoft.Win32;

namespace IWorks.Manager.Platform;

/// <summary>
/// 登录自启动（PRD START-001/002/003）。使用当前用户 Run 项，不写系统级服务。
/// Phase 3：需在 Windows 实机验证注册表写入与卸载清理（UPDATE-006）。
/// </summary>
public sealed class StartupManager
{
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "WayneOSDesktop";

    public StartupStatus GetStatus()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: false);
            var value = key?.GetValue(ValueName) as string;
            return string.IsNullOrWhiteSpace(value)
                ? new StartupStatus(false, false, "未开启：登录系统后不会自动启动。")
                : new StartupStatus(true, false, "已开启：登录系统后会自动启动。");
        }
        catch (Exception ex)
        {
            System.Diagnostics.Debug.WriteLine(ex);
            return new StartupStatus(false, false, "无法读取自启动状态，请检查系统设置。");
        }
    }

    public void SetEnabled(bool enabled)
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true)
                        ?? Registry.CurrentUser.CreateSubKey(RunKeyPath, writable: true);

        if (enabled)
        {
            var executable = Environment.ProcessPath ?? throw new InvalidOperationException("无法确定可执行文件路径");
            key.SetValue(ValueName, $"\"{executable}\"");
        }
        else if (key.GetValue(ValueName) is not null)
        {
            key.DeleteValue(ValueName, throwOnMissingValue: false);
        }
    }
}
