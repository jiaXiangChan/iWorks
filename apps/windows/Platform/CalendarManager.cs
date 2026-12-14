namespace IWorks.Manager.Platform;

/// <summary>
/// 系统日历（PRD PERM-002/003）。
///
/// Windows 的 Appointments API 需要 MSIX 包身份与 AppointmentsCapability，
/// 未打包运行（WindowsPackageType=None）时不可用。Phase 3 决策：
/// 要么改为打包分发，要么接入 Outlook/Graph；在那之前如实返回 Unsupported，
/// 不允许伪造授权状态（PERM-006：拒绝单项权限不影响其他模块）。
/// </summary>
public sealed class CalendarManager
{
    public CalendarPermission GetPermission() => CalendarPermission.Unsupported;

    public Task<bool> RequestAccessAsync()
    {
        return Task.FromResult(false);
    }
}
