// =============================================================================
//  Exchange Log Report - engine, part 3b: the browser of the portal
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The portal reads the database, which only the administrators (and the collector) can read: it runs elevated. The browser must not: a browser that
//  inherits the elevated token of the console would hold the rights of an administrator and the token of the portal. So an elevated portal asks the
//  Explorer shell of the session, which runs with the normal token of the logged-on user, to open the address (the shell's ShellExecute through the
//  desktop view: the documented way to start an unelevated process from an elevated one).
//
//    Security.PortalBrowser = 'AsIs'       the process is started as before (the browser gets the token of the portal)
//    not elevated                          the process is started as before (the token is not elevated)
//    elevated, no shell in this session    no browser: the portal says so (Server Core, a scheduled task, a remote PowerShell session)
//    elevated, the shell is another account  no browser: the token would go to the browser of another account
//    elevated, the shell is itself elevated  the browser is elevated whatever this tool does: it opens, with a note
//    elevated, the shell is the same account, not elevated  the shell opens the browser: medium integrity, the normal case
// =============================================================================
using System;
using System.Diagnostics;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Principal;

namespace ExchangeLogReport
{
    public enum PortalBrowserAction { StartProcess, StartThroughShell, StartProcessElevatedDesktop, PrintAddress }

    public sealed class PortalBrowserPlan
    {
        public PortalBrowserAction Action;
        /// <summary>The line the portal prints (null: nothing to say).</summary>
        public string Note;
    }

    public static class PortalBrowser
    {
        /// <summary>Which way opens the browser, from what is known about the session. Pure: the tests drive it with every combination.</summary>
        public static PortalBrowserPlan Plan(string mode, bool elevated, bool shellFound, bool shellSameAccount, bool shellElevated)
        {
            if (string.Equals(mode, "AsIs", StringComparison.OrdinalIgnoreCase) || !elevated) return new PortalBrowserPlan { Action = PortalBrowserAction.StartProcess };
            if (!shellFound)
                return new PortalBrowserPlan { Action = PortalBrowserAction.PrintAddress, Note = "No browser was opened: this session has no desktop shell (Server Core, a scheduled task or a remote session)." };
            if (!shellSameAccount)
                return new PortalBrowserPlan { Action = PortalBrowserAction.PrintAddress, Note = "No browser was opened: the desktop of this session belongs to another account than this console, and a browser started there would receive the token of this portal." };
            if (shellElevated)
                return new PortalBrowserPlan { Action = PortalBrowserAction.StartProcessElevatedDesktop,
                    Note = "This session is not filtered by User Account Control: the browser runs with administrator rights. Use a named administrator account with User Account Control for the portal." };
            return new PortalBrowserPlan { Action = PortalBrowserAction.StartThroughShell };
        }

        public static bool IsElevated()
        {
            using (var identity = WindowsIdentity.GetCurrent()) return identity.IsSystem || new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator);
        }

        /// <summary>
        /// Decides how to open the address and opens it through the desktop shell when that is the way; the caller starts the process itself for
        /// StartProcess and StartProcessElevatedDesktop, and prints the address for PrintAddress. A failure of the shell never falls back to the
        /// elevated process: the address is printed instead.
        /// </summary>
        public static PortalBrowserPlan Open(string url, string mode, Action<string> say)
        {
            bool elevated = !string.Equals(mode, "AsIs", StringComparison.OrdinalIgnoreCase) && IsElevated();
            DesktopShell shell = null;
            try
            {
                if (elevated) shell = DesktopShell.Find();
                var plan = Plan(mode, elevated, shell != null, shell != null && shell.SameAccount, shell != null && shell.Elevated);
                if (plan.Note != null && say != null) say(plan.Note);
                if (plan.Action == PortalBrowserAction.StartThroughShell)
                {
                    try { shell.Execute(url); }
                    catch (Exception e) when (e is COMException || e is TargetInvocationException || e is InvalidCastException)
                    {
                        plan = new PortalBrowserPlan { Action = PortalBrowserAction.PrintAddress, Note = "No browser was opened: the desktop shell could not open it." };
                        if (say != null) say(plan.Note);
                    }
                }
                return plan;
            }
            finally { if (shell != null) shell.Dispose(); }
        }
    }

    /// <summary>The Explorer shell of the current session: its account, whether it is elevated, and the ShellExecute of its desktop view.</summary>
    sealed class DesktopShell : IDisposable
    {
        public bool SameAccount, Elevated;
        object _application;

        [ComImport, Guid("85CB6900-4D95-11CF-960C-0080C7F4EE85"), InterfaceType(ComInterfaceType.InterfaceIsDual)]
        interface IShellWindows
        {
            [PreserveSig] int GetCount(out int count);
            [PreserveSig] int Item(object index, [MarshalAs(UnmanagedType.IDispatch)] out object folder);
            [PreserveSig] int NewEnum([MarshalAs(UnmanagedType.IUnknown)] out object enumerator);
            [PreserveSig] int Register();
            [PreserveSig] int RegisterPending();
            [PreserveSig] int Revoke();
            [PreserveSig] int OnNavigate();
            [PreserveSig] int OnActivated();
            [PreserveSig] int FindWindowSW(ref object location, ref object locationRoot, int windowClass, out int hwnd, int options, [MarshalAs(UnmanagedType.IDispatch)] out object dispatch);
        }

        [ComImport, Guid("6D5140C1-7436-11CE-8034-00AA006009FA"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IExlServiceProvider
        {
            [PreserveSig] int QueryService(ref Guid service, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out object result);
        }

        [ComImport, Guid("000214E2-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IShellBrowser
        {
            [PreserveSig] int GetWindow();
            [PreserveSig] int ContextSensitiveHelp();
            [PreserveSig] int InsertMenusSB();
            [PreserveSig] int SetMenuSB();
            [PreserveSig] int RemoveMenusSB();
            [PreserveSig] int SetStatusTextSB();
            [PreserveSig] int EnableModelessSB();
            [PreserveSig] int TranslateAcceleratorSB();
            [PreserveSig] int BrowseObject();
            [PreserveSig] int GetViewStateStream();
            [PreserveSig] int GetControlWindow();
            [PreserveSig] int SendControlMsg();
            [PreserveSig] int QueryActiveShellView([MarshalAs(UnmanagedType.Interface)] out object view);
        }

        [ComImport, Guid("000214E3-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IShellView
        {
            [PreserveSig] int GetWindow();
            [PreserveSig] int ContextSensitiveHelp();
            [PreserveSig] int TranslateAccelerator();
            [PreserveSig] int EnableModeless();
            [PreserveSig] int UIActivate();
            [PreserveSig] int Refresh();
            [PreserveSig] int CreateViewWindow();
            [PreserveSig] int DestroyViewWindow();
            [PreserveSig] int GetCurrentInfo();
            [PreserveSig] int AddPropertySheetPages();
            [PreserveSig] int SaveViewState();
            [PreserveSig] int SelectItem();
            [PreserveSig] int GetItemObject(uint aspect, ref Guid riid, [MarshalAs(UnmanagedType.IDispatch)] out object result);
        }

        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, uint processId);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int information, out uint value, int length, out int returned);

        static readonly Guid TopLevelBrowser = new Guid("4C96BE40-915C-11CF-99D3-00AA004AE837");
        static readonly Guid ShellBrowserId = new Guid("000214E2-0000-0000-C000-000000000046");
        static readonly Guid DispatchId = new Guid("00020400-0000-0000-C000-000000000046");

        /// <summary>The shell of this session, or null when there is none (no Explorer window: Server Core, session 0, a remote session without a desktop).</summary>
        public static DesktopShell Find()
        {
            object windows = null, found = null, browserObject = null, viewObject = null, folderView = null;
            try
            {
                if (Process.GetCurrentProcess().SessionId == 0) return null;
                var type = Type.GetTypeFromCLSID(new Guid("9BA05972-F6A8-11CF-A442-00A0C90A8F39"));
                windows = Activator.CreateInstance(type);
                object location = 0, locationRoot = null;
                int hwnd;
                // SWC_DESKTOP = 8, SWFO_NEEDDISPATCH = 1
                if (((IShellWindows)windows).FindWindowSW(ref location, ref locationRoot, 8, out hwnd, 1, out found) != 0 || found == null) return null;
                var service = (IExlServiceProvider)found;
                Guid top = TopLevelBrowser, browserId = ShellBrowserId;
                if (service.QueryService(ref top, ref browserId, out browserObject) != 0 || browserObject == null) return null;
                if (((IShellBrowser)browserObject).QueryActiveShellView(out viewObject) != 0 || viewObject == null) return null;
                Guid dispatch = DispatchId;
                // SVGIO_BACKGROUND = 0: the folder view of the desktop, whose Application is the shell automation object.
                if (((IShellView)viewObject).GetItemObject(0, ref dispatch, out folderView) != 0 || folderView == null) return null;
                object application = folderView.GetType().InvokeMember("Application", BindingFlags.GetProperty, null, folderView, null);
                if (application == null) return null;
                var shell = new DesktopShell { _application = application };
                shell.Describe((IntPtr)hwnd);
                return shell;
            }
            catch (Exception e) when (e is COMException || e is InvalidCastException || e is TargetInvocationException || e is TypeLoadException || e is PlatformNotSupportedException)
            {
                return null;
            }
            finally
            {
                foreach (object o in new[] { windows, found, browserObject, viewObject, folderView })
                    if (o != null && Marshal.IsComObject(o)) Marshal.ReleaseComObject(o);
            }
        }

        /// <summary>The account and the elevation of the process that owns the shell window.</summary>
        void Describe(IntPtr window)
        {
            uint processId;
            GetWindowThreadProcessId(window, out processId);
            if (processId == 0) { SameAccount = false; return; }
            // PROCESS_QUERY_LIMITED_INFORMATION, TOKEN_QUERY
            IntPtr process = OpenProcess(0x1000, false, processId), token = IntPtr.Zero;
            if (process == IntPtr.Zero) { SameAccount = false; return; }
            try
            {
                if (!OpenProcessToken(process, 0x8, out token)) { SameAccount = false; return; }
                using (var identity = new WindowsIdentity(token))
                using (var self = WindowsIdentity.GetCurrent())
                {
                    SameAccount = identity.User != null && self.User != null && identity.User.Equals(self.User);
                }
                uint elevation; int returned;
                // TokenElevation = 20
                Elevated = GetTokenInformation(token, 20, out elevation, 4, out returned) && elevation != 0;
            }
            finally
            {
                if (token != IntPtr.Zero) CloseHandle(token);
                CloseHandle(process);
            }
        }

        /// <summary>Opens the address through the shell: the browser starts with the token of the shell.</summary>
        public void Execute(string url)
        {
            _application.GetType().InvokeMember("ShellExecute", BindingFlags.InvokeMethod, null, _application, new object[] { url, "", "", "open", 1 });
        }

        public void Dispose()
        {
            if (_application != null && Marshal.IsComObject(_application)) Marshal.ReleaseComObject(_application);
            _application = null;
        }
    }
}
