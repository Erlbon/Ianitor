# TestWindow.ps1 - for host tests that close an own tool's window from outside, as Effigi's close request does
# (Close-IanitorWinProcessWindow, 1508). Dot-source this file, then:
#   Find-IanitorTestWindow -ProcessId <pid> -TitleStart 'Ianitor - Salvage'    # the form's handle, or [IntPtr]::Zero
#   Close-IanitorTestWindow -ProcessId <pid> -TitleStart 'Ianitor - Salvage'   # posts WM_CLOSE; $false = no such window
# Why not Process.MainWindowHandle / CloseMainWindow(): in test mode the window is off screen and out of the taskbar
# (Set-IanitorOffscreen, 4 Dec 2026). ShowInTaskbar = $false gives the form a hidden owner, and MainWindowHandle skips
# owned windows, so it stays 0 and CloseMainWindow() sends nothing. These look through the process's own top-level
# windows by title instead, and post the same WM_CLOSE that CloseMainWindow sends. Real use is not affected: outside
# test mode the window is in the taskbar. Nothing here touches a disk or the network. ASCII only.
if (-not ('IanitorTest.TestWindow' -as [type])) {
    Add-Type -Namespace IanitorTest -Name TestWindow -MemberDefinition @'
public delegate bool EnumProc(System.IntPtr h, System.IntPtr l);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, System.IntPtr l);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr h, out uint pid);
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] public static extern int GetWindowText(System.IntPtr h, System.Text.StringBuilder s, int n);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool PostMessage(System.IntPtr h, uint m, System.IntPtr w, System.IntPtr l);
public static System.IntPtr Find(int pid, string titleStart) {
    System.IntPtr hit = System.IntPtr.Zero;
    EnumWindows(delegate (System.IntPtr h, System.IntPtr l) {
        uint id; GetWindowThreadProcessId(h, out id);
        if (id != (uint)pid) { return true; }
        System.Text.StringBuilder sb = new System.Text.StringBuilder(256); GetWindowText(h, sb, 256);
        if (sb.ToString().StartsWith(titleStart, System.StringComparison.Ordinal)) { hit = h; return false; }
        return true;
    }, System.IntPtr.Zero);
    return hit;
}
'@
}

function Find-IanitorTestWindow([int]$ProcessId, [string]$TitleStart) {
    return [IanitorTest.TestWindow]::Find($ProcessId, $TitleStart)
}

function Close-IanitorTestWindow([int]$ProcessId, [string]$TitleStart) {
    $h = [IanitorTest.TestWindow]::Find($ProcessId, $TitleStart)
    if ($h -eq [IntPtr]::Zero) { return $false }
    return [IanitorTest.TestWindow]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)   # WM_CLOSE
}
