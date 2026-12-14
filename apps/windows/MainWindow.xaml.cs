using IWorks.Manager.Platform;
using Microsoft.UI.Xaml;

namespace IWorks.Manager;

public sealed partial class MainWindow : Window
{
    private readonly ServiceManager _service = new();
    private readonly StartupManager _startup = new();

    public MainWindow()
    {
        InitializeComponent();
        _ = RefreshAsync();
    }

    private async Task RefreshAsync()
    {
        var status = await _service.GetStatusAsync();
        StatusText.Text = status.Error is null
            ? $"{status.State} · 127.0.0.1:{status.Port} · {status.Version ?? "—"}"
            : $"{status.State} · {status.Error}";
        StartupText.Text = _startup.GetStatus().Detail;
    }

    private async void OnStart(object sender, RoutedEventArgs e)
    {
        try { await _service.StartAsync(); }
        catch (Exception ex) { StatusText.Text = ex.Message; }
        await RefreshAsync();
    }

    private async void OnStop(object sender, RoutedEventArgs e)
    {
        await _service.StopAsync();
        await RefreshAsync();
    }

    private async void OnRestart(object sender, RoutedEventArgs e)
    {
        try { await _service.RestartAsync(); }
        catch (Exception ex) { StatusText.Text = ex.Message; }
        await RefreshAsync();
    }

    private async void OnOpenWorkbench(object sender, RoutedEventArgs e)
    {
        await Windows.System.Launcher.LaunchUriAsync(new Uri(_service.BaseUrl));
    }
}
