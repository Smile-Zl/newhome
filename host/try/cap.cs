using System; using System.Runtime.InteropServices; using System.Threading; using System.IO;
using Windows.Graphics.Capture; using Windows.Graphics.DirectX.Direct3D11; using Windows.Graphics.DirectX; using Windows.Graphics.Imaging;
[ComImport, Guid("3628E81B-3CAC-4C60-B7F4-23CE0E0C3356"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IInterop { IntPtr CreateForWindow(IntPtr w, ref Guid iid); }
static class P {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string c, string t);
  [DllImport("d3d11.dll")] static extern int D3D11CreateDevice(IntPtr a, int t, IntPtr s, uint f, IntPtr l, uint n, uint v, out IntPtr dev, IntPtr fl, out IntPtr ctx);
  [DllImport("d3d11.dll")] static extern int CreateDirect3D11DeviceFromDXGIDevice(IntPtr d, out IntPtr g);
  [DllImport("combase.dll", CharSet = CharSet.Unicode)] static extern int WindowsCreateString(string s, int n, out IntPtr h);
  [DllImport("combase.dll")] static extern int RoGetActivationFactory(IntPtr h, ref Guid iid, out IntPtr f);
  static T Wait<T>(Windows.Foundation.IAsyncOperation<T> o) { while (o.Status == Windows.Foundation.AsyncStatus.Started) Thread.Sleep(10); return o.GetResults(); }
  static void Main(string[] a) {
    IntPtr w = FindWindowW("YowoIsle", a.Length > 1 ? a[1] : null), h, f, dev, ctx, dx, g; if (w == IntPtr.Zero) { Console.WriteLine("no window"); return; }
    string n = "Windows.Graphics.Capture.GraphicsCaptureItem"; WindowsCreateString(n, n.Length, out h); Guid ig = typeof(IInterop).GUID; Marshal.ThrowExceptionForHR(RoGetActivationFactory(h, ref ig, out f));
    Guid it = new Guid("79C3F95B-31F7-4EC2-A464-632EF5D30760"); var item = (GraphicsCaptureItem)Marshal.GetObjectForIUnknown(((IInterop)Marshal.GetObjectForIUnknown(f)).CreateForWindow(w, ref it));
    Marshal.ThrowExceptionForHR(D3D11CreateDevice(IntPtr.Zero, 1, IntPtr.Zero, 0x20, IntPtr.Zero, 0, 7, out dev, IntPtr.Zero, out ctx)); Guid id = new Guid("54ec77fa-1377-44e6-8c32-88fd5f44c84c"); Marshal.QueryInterface(dev, ref id, out dx);
    Marshal.ThrowExceptionForHR(CreateDirect3D11DeviceFromDXGIDevice(dx, out g)); var d = (IDirect3DDevice)Marshal.GetObjectForIUnknown(g);
    var pool = Direct3D11CaptureFramePool.CreateFreeThreaded(d, DirectXPixelFormat.B8G8R8A8UIntNormalized, 2, item.Size); var s = pool.CreateCaptureSession(item); s.StartCapture();
    Direct3D11CaptureFrame fr = null; for (int i = 0; i < 200 && fr == null; i++) { Thread.Sleep(20); fr = pool.TryGetNextFrame(); } if (fr == null) { Console.WriteLine("no frame"); return; }
    var bmp = Wait(SoftwareBitmap.CreateCopyFromSurfaceAsync(fr.Surface, BitmapAlphaMode.Premultiplied)); int W = bmp.PixelWidth, H = bmp.PixelHeight; var buf = new Windows.Storage.Streams.Buffer((uint)(W * H * 4)); bmp.CopyToBuffer(buf);
    var bytes = new byte[W * H * 4]; Windows.Storage.Streams.DataReader.FromBuffer(buf).ReadBytes(bytes); File.WriteAllBytes(a[0], bytes); Console.WriteLine(W + " " + H);
  }
}
