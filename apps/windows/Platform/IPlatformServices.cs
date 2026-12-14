namespace IWorks.Manager.Platform;

public sealed record PlatformInfo(string Os, string Version, string Arch);

public sealed record StartupStatus(bool Enabled, bool RequiresApproval, string Detail);

public sealed record ServiceStatusSnapshot(string State, int Port, int? Pid, string? Version, string? Error);

public enum CalendarPermission
{
    NotDetermined,
    Denied,
    Restricted,
    Granted,
    Unsupported
}

/// <summary>
/// 跨平台管理层统一能力（TAS 4.1）。macOS 的 Swift 实现与本接口语义一致：
/// 业务前端不直接调用系统 API，一律经由管理层。
/// </summary>
public interface IPlatformServices
{
    string GetAppVersion();
    PlatformInfo GetPlatformInfo();
    StartupStatus GetStartupStatus();
    void SetStartupEnabled(bool enabled);
    Task<ServiceStatusSnapshot> GetServiceStatusAsync(CancellationToken cancellationToken = default);
    Task StartServiceAsync(CancellationToken cancellationToken = default);
    Task StopServiceAsync();
    Task RestartServiceAsync(CancellationToken cancellationToken = default);
    CalendarPermission GetCalendarPermission();
    Task<bool> RequestCalendarPermissionAsync();
    Task SendNotificationAsync(string title, string body);
    void OpenWorkbench();
    void OpenLogDirectory();
}
