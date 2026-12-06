using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class KeyboardApi
{
    [StructLayout(LayoutKind.Sequential)]
    private struct InputProfile
    {
        public uint Type;
        public ushort Language;
        public Guid ClassId;
        public Guid ProfileId;
        public Guid CategoryId;
        public IntPtr Substitute;
        public uint Capabilities;
        public IntPtr Layout;
        public uint Flags;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct EnabledProfile
    {
        public uint Type;
        public ushort Language;
        public Guid ClassId;
        public Guid ProfileId;
        public Guid CategoryId;
        public uint Substitute;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string Id;
    }

    [DllImport("input.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern uint EnumEnabledLayoutOrTip(string user, string system, string software,
        [Out] EnabledProfile[] profiles, uint count);

    [ComImport, Guid("71c6e74c-0f28-11d8-a82a-00065b84435c")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IInputProfileManager
    {
        [PreserveSig]
        int ActivateProfile(uint type, ushort lang, ref Guid clsid, ref Guid profile, IntPtr layout, uint flags);
        [PreserveSig]
        int DeactivateProfile(uint type, ushort lang, ref Guid clsid, ref Guid profile, IntPtr layout, uint flags);
        [PreserveSig]
        int GetProfile(uint type, ushort lang, ref Guid clsid, ref Guid profile, IntPtr layout, out InputProfile result);
    }

    [DllImport("user32.dll")]
    private static extern int GetKeyboardLayoutList(int count, [Out] IntPtr[] layouts);

    [DllImport("user32.dll")]
    public static extern uint MapVirtualKeyExW(uint code, uint kind, IntPtr layout);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int ToUnicodeEx(uint key, uint scan, byte[] state,
        [Out] StringBuilder text, int length, uint flags, IntPtr layout);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern IntPtr LoadLibraryExW(string file, IntPtr reserved, uint flags);

    [DllImport("kernel32.dll")]
    private static extern bool FreeLibrary(IntPtr module);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern int LoadStringW(IntPtr module, uint id, StringBuilder text, int capacity);

    public static IntPtr[] Layouts()
    {
        int count = GetKeyboardLayoutList(0, null);
        IntPtr[] result = new IntPtr[count];
        int actual = GetKeyboardLayoutList(result.Length, result);
        Array.Resize(ref result, actual);
        return result;
    }

    public static bool IsEnabledInTextServices(IntPtr layout)
    {
        var type = Type.GetTypeFromCLSID(new Guid("33c53a50-f456-4884-b049-85fd643ecfed"), true);
        var manager = (IInputProfileManager)Activator.CreateInstance(type);
        try
        {
            Guid clsid = Guid.Empty, profile = Guid.Empty;
            InputProfile result;
            int hr = manager.GetProfile(2, 0x0409, ref clsid, ref profile, layout, out result);
            if (hr < 0) Marshal.ThrowExceptionForHR(hr);
            return hr == 0 && result.Type == 2 && result.Language == 0x0409 && (result.Flags & 2) != 0;
        }
        finally { Marshal.ReleaseComObject(manager); }
    }

    public static string[] EnabledEnglishKeyboards()
    {
        uint count = EnumEnabledLayoutOrTip(null, null, null, null, 0);
        if (count > 1024) throw new InvalidOperationException("Unexpected enabled-profile count.");
        var profiles = new EnabledProfile[count];
        uint actual = EnumEnabledLayoutOrTip(null, null, null, profiles, count);
        var results = new System.Collections.Generic.List<string>();
        for (int i = 0; i < Math.Min(count, actual); i++)
            if (profiles[i].Type == 2 && profiles[i].Language == 0x0409) results.Add(profiles[i].Id);
        return results.ToArray();
    }

    public static string Character(uint key, uint scan, IntPtr layout, bool caps, uint flags, int[] modifiers)
    {
        byte[] state = new byte[256];
        if (caps) state[0x14] = 1;
        if (modifiers != null)
            foreach (int modifier in modifiers) state[modifier] = 0x80;
        StringBuilder text = new StringBuilder(16);
        // Bit 2 prevents updates to the thread's dead-key state on Windows 10 1607+.
        int count = ToUnicodeEx(key, scan, state, text, text.Capacity, flags | 4, layout);
        if (count < 0) throw new InvalidOperationException("Unexpected dead key for VK 0x" + key.ToString("X2"));
        // The native API may return a literal NUL for Ctrl+Shift+2. Keep it
        // distinct from no character, even though StringBuilder marshaling trims it.
        if (count == 1 && text.Length == 0) return "\0";
        return count == 0 ? "" : text.ToString();
    }

    public static string DisplayName(string file)
    {
        IntPtr module = LoadLibraryExW(file, IntPtr.Zero, 0x22);
        if (module == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
        try
        {
            StringBuilder buffer = new StringBuilder(256);
            if (LoadStringW(module, 1000, buffer, buffer.Capacity) == 0)
                throw new Win32Exception(Marshal.GetLastWin32Error());
            return buffer.ToString();
        }
        finally { FreeLibrary(module); }
    }
}
