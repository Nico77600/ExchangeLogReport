// =====================================================================================================================
// The zone that Windows maps a path to, and the network path behind a mapped drive. Used before a helper script is started under Windows PowerShell,
// whose execution policy depends on the zone of the file. It is part of the engine so that a package compiles nothing at all.
// =====================================================================================================================
using System;
using System.Runtime.InteropServices;
using System.Text;

namespace ExchangeLogReport
{
    [ComImport, Guid("79eac9ee-baf9-11ce-8c82-00aa004ba90b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IInternetSecurityManager
    {
        [PreserveSig] int SetSecuritySite(IntPtr site);
        [PreserveSig] int GetSecuritySite(out IntPtr site);
        [PreserveSig] int MapUrlToZone([MarshalAs(UnmanagedType.LPWStr)] string url, out uint zone, uint flags);
    }

    public static class ZoneMapper
    {
        [DllImport("urlmon.dll")] static extern int CoInternetCreateSecurityManager(IntPtr site, out IInternetSecurityManager manager, uint reserved);
        [DllImport("mpr.dll", CharSet = CharSet.Unicode)] static extern int WNetGetConnection(string local, StringBuilder remote, ref int length);

        /// <summary>The zone of a path or URL (0 this computer, 1 intranet, 2 trusted sites, 3 Internet, 4 restricted sites), or -1 when Windows cannot say.</summary>
        public static int UrlZone(string path)
        {
            IInternetSecurityManager manager;
            if (CoInternetCreateSecurityManager(IntPtr.Zero, out manager, 0) != 0 || manager == null) return -1;
            try { uint zone; return manager.MapUrlToZone(path, out zone, 0) == 0 ? (int)zone : -1; }
            finally { Marshal.ReleaseComObject(manager); }
        }

        /// <summary>The UNC path behind a mapped network drive ("Z:"), or null when the drive is not a mapped network drive.</summary>
        public static string NetworkPath(string drive)
        {
            var remote = new StringBuilder(1024); int length = remote.Capacity;
            return WNetGetConnection(drive, remote, ref length) == 0 ? remote.ToString() : null;
        }
    }
}
