using System.IO.Pipes;

namespace Brimly;

/// One copy of Brimly at a time. A second launch tells the first to open Settings.
public static class SingleInstance
{
    static Mutex? mutex;
    static string PipeName => "Brimly.Instance." + Environment.UserName;

    public static bool TryClaim()
    {
        mutex = new Mutex(true, "Local\\Brimly.SingleInstance", out bool created);
        return created;
    }

    public static void PokeFirst()
    {
        try
        {
            using var c = new NamedPipeClientStream(".", PipeName, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            c.Connect(1500);
            c.WriteByte(1);
        }
        catch { }
    }

    public static void Listen(Action onPoke)
    {
        new Thread(() =>
        {
            while (true)
            {
                try
                {
                    using var s = new NamedPipeServerStream(PipeName, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.CurrentUserOnly);
                    s.WaitForConnection();
                    s.ReadByte();
                    onPoke();
                }
                catch (Exception e) { Log.Warn("Instance pipe: " + e.Message); Thread.Sleep(2000); }
            }
        }) { IsBackground = true, Name = "instance" }.Start();
    }
}
