using System;
using System.Diagnostics;
using System.IO;
using System.ServiceProcess;

public sealed class AntidpiServiceHost : ServiceBase
{
    private Process child;

    public AntidpiServiceHost()
    {
        ServiceName = "antidpi";
        CanStop = true;
        CanShutdown = true;
        AutoLog = false;
    }

    protected override void OnStart(string[] args)
    {
        string root = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(root, "antidpi-service.ps1");
        string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "System32\\WindowsPowerShell\\v1.0\\powershell.exe");
        var start = new ProcessStartInfo
        {
            FileName = powershell,
            Arguments = "-NoLogo -NoProfile -ExecutionPolicy Bypass -File \"" + script + "\" --service",
            WorkingDirectory = root,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = false,
            RedirectStandardError = false
        };
        child = Process.Start(start);
    }

    protected override void OnStop()
    {
        if (child == null) return;
        try { if (!child.HasExited) child.Kill(); } catch { }
        child.Dispose();
        child = null;
    }

    protected override void OnShutdown()
    {
        OnStop();
        base.OnShutdown();
    }

    public static void Main()
    {
        ServiceBase.Run(new AntidpiServiceHost());
    }
}
