using System.Runtime.InteropServices;
using System.Runtime.InteropServices.Marshalling;

namespace SkillShell;

/// ショートカットを作る。よく使われる WScript.Shell は、Windowsの言語によって日本語の名前を扱えないので、使わない。
static partial class Shortcut
{
    public static bool Create(string link, string target)
    {
        try
        {
            Marshal.ThrowExceptionForHR(CoCreateInstance(new Guid("00021401-0000-0000-C000-000000000046"), 0, 1, typeof(IShellLink).GUID, out var made));
            made.SetPath(target);
            made.SetWorkingDirectory(Path.GetDirectoryName(target)!);
            ((IPersistFile)made).Save(link, true);
            return true;
        }
        catch (Exception error) when (error is COMException or IOException or UnauthorizedAccessException or InvalidCastException) { return false; }
    }

    [LibraryImport("ole32")]
    private static partial int CoCreateInstance(in Guid type, nint outer, uint context, in Guid wanted, out IShellLink made);

    // 使わないものも、順番を合わせるために並べる。
    [GeneratedComInterface(StringMarshalling = StringMarshalling.Utf16), Guid("000214F9-0000-0000-C000-000000000046")]
    internal partial interface IShellLink
    {
        void GetPath(nint path, int size, nint data, uint flags);
        void GetIDList(out nint list);
        void SetIDList(nint list);
        void GetDescription(nint name, int size);
        void SetDescription(string name);
        void GetWorkingDirectory(nint folder, int size);
        void SetWorkingDirectory(string folder);
        void GetArguments(nint arguments, int size);
        void SetArguments(string arguments);
        void GetHotkey(out ushort key);
        void SetHotkey(ushort key);
        void GetShowCmd(out int command);
        void SetShowCmd(int command);
        void GetIconLocation(nint path, int size, out int index);
        void SetIconLocation(string path, int index);
        void SetRelativePath(string path, uint reserved);
        void Resolve(nint window, uint flags);
        void SetPath(string path);
    }

    [GeneratedComInterface(StringMarshalling = StringMarshalling.Utf16), Guid("0000010B-0000-0000-C000-000000000046")]
    internal partial interface IPersistFile
    {
        void GetClassID(out Guid id);
        [PreserveSig] int IsDirty();
        void Load(string file, uint mode);
        void Save(string? file, [MarshalAs(UnmanagedType.Bool)] bool remember);
        void SaveCompleted(string file);
        void GetCurFile(out nint file);
    }
}
