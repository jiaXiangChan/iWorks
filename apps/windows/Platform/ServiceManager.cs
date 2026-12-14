using System.Diagnostics;
using System.Net.Http;
using System.Text.Json;

namespace IWorks.Manager.Platform;

/// <summary>
/// Python 后端托管（TAS 6.1）：拉起、探活、回收，端口冲突识别。
/// Phase 3：需在 Windows 实机用真实 python.exe 验证（含退出码 75 重启语义）。
/// </summary>
public sealed class ServiceManager : IDisposable
{
    private const int DefaultPort = 8787;
    private const int RestartExitCode = 75;

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(2) };
    private Process? _process;

    public int Port { get; set; } = DefaultPort;
    public bool IsRunning => _process is { HasExited: false };
    public string BaseUrl => $"http://127.0.0.1:{Port}";

    public static string DataDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "WayneOS");

    public static string LogDirectory => Path.Combine(DataDirectory, "logs");

    private static string BackendRoot =>
        Environment.GetEnvironmentVariable("IWORKS_BACKEND_ROOT")
        ?? Path.Combine(AppContext.BaseDirectory, "backend");

    public async Task StartAsync(CancellationToken cancellationToken = default)
    {
        if (IsRunning) return;

        var entry = Path.Combine(BackendRoot, "main.py");
        if (!File.Exists(entry))
        {
            throw new FileNotFoundException("找不到后端入口 main.py，请确认安装包内含 backend/", entry);
        }

        Directory.CreateDirectory(LogDirectory);
        var logPath = Path.Combine(LogDirectory, "launcher.log");

        var python = Environment.GetEnvironmentVariable("IWORKS_PYTHON") ?? "python";
        var startInfo = new ProcessStartInfo(python)
        {
            WorkingDirectory = BackendRoot,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        startInfo.ArgumentList.Add(entry);
        startInfo.ArgumentList.Add("--port");
        startInfo.ArgumentList.Add(Port.ToString());
        startInfo.ArgumentList.Add("--data-dir");
        startInfo.ArgumentList.Add(DataDirectory);
        startInfo.Environment["PYTHONUNBUFFERED"] = "1";
        startInfo.Environment["IWORKS_DATA_DIR"] = DataDirectory;

        var process = new Process { StartInfo = startInfo, EnableRaisingEvents = true };
        process.OutputDataReceived += (_, args) => AppendLog(logPath, args.Data);
        process.ErrorDataReceived += (_, args) => AppendLog(logPath, args.Data);
        process.Exited += (_, _) =>
        {
            // 退出码 75 表示「请求重启」，由管理层重新拉起（TAS 6.3）
            if (process.ExitCode == RestartExitCode) _ = RestartAsync();
        };

        if (!process.Start()) throw new InvalidOperationException("无法启动后端进程");
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        _process = process;

        await WaitForHealthAsync(TimeSpan.FromSeconds(25), cancellationToken);
    }

    public Task StopAsync()
    {
        if (_process is { HasExited: false } process)
        {
            try { process.Kill(entireProcessTree: true); } catch { /* 已退出 */ }
            process.WaitForExit(3000);
        }
        _process = null;
        return Task.CompletedTask;
    }

    public async Task RestartAsync(CancellationToken cancellationToken = default)
    {
        await StopAsync();
        await StartAsync(cancellationToken);
    }

    public async Task<ServiceStatusSnapshot> GetStatusAsync(CancellationToken cancellationToken = default)
    {
        if (!IsRunning)
        {
            return new ServiceStatusSnapshot("Stopped", Port, null, null, null);
        }

        try
        {
            using var response = await _http.GetAsync($"{BaseUrl}/api/health", cancellationToken);
            if (!response.IsSuccessStatusCode)
            {
                return new ServiceStatusSnapshot("Degraded", Port, _process?.Id, null, $"HTTP {(int)response.StatusCode}");
            }

            using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(cancellationToken));
            var root = document.RootElement;
            var version = root.TryGetProperty("version", out var v) ? v.GetString() : null;
            return new ServiceStatusSnapshot("Running", Port, _process?.Id, version, null);
        }
        catch (Exception ex)
        {
            return new ServiceStatusSnapshot("Error", Port, _process?.Id, null, ex.Message);
        }
    }

    private async Task WaitForHealthAsync(TimeSpan timeout, CancellationToken cancellationToken)
    {
        var deadline = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < deadline)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (_process is { HasExited: true })
            {
                throw new InvalidOperationException("后端进程已退出，请查看 logs/launcher.log");
            }
            try
            {
                using var response = await _http.GetAsync($"{BaseUrl}/api/health", cancellationToken);
                if (response.IsSuccessStatusCode) return;
            }
            catch
            {
                // 未就绪是常态
            }
            await Task.Delay(400, cancellationToken);
        }
        throw new TimeoutException($"后端在 {timeout.TotalSeconds:0} 秒内未就绪");
    }

    private static void AppendLog(string path, string? line)
    {
        if (string.IsNullOrEmpty(line)) return;
        try { File.AppendAllText(path, line + Environment.NewLine); } catch { /* 日志失败不阻断 */ }
    }

    public void Dispose()
    {
        _process?.Dispose();
        _http.Dispose();
    }
}
