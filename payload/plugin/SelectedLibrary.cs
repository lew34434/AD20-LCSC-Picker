using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;

internal static class SelectedLibrary
{
    private const string LibraryName = "SelectedParts";
    private const string SchFile = LibraryName + ".SchLib";
    private const string PcbFile = LibraryName + ".PcbLib";
    private static readonly Encoding MetadataEncoding = new UTF8Encoding(true);

    internal static string Cache(string code, string baseDirectory)
    {
        if (!Regex.IsMatch(code, @"\AC[0-9]{1,12}\z"))
            return "Invalid LCSC part number.";

        // One writer owns the native library pair, including across AD sessions.
        try
        {
            string configuration = Path.Combine(baseDirectory, "selected-library.path");
            string library = "";
            if (File.Exists(configuration))
            {
                using (var reader = File.OpenText(configuration))
                    library = (reader.ReadLine() ?? "").Trim();
            }
            if (library.Length == 0) library = Path.Combine(baseDirectory, "selected-library");
            Directory.CreateDirectory(library);
            using (var writerLock = new FileStream(Path.Combine(library, "write.lock"),
                FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                return CacheLocked(code, baseDirectory, library);
            }
        }
        catch (UnauthorizedAccessException)
        {
            return "Cannot write to the selected-parts library.";
        }
        catch (IOException)
        {
            return "Library is busy or open for editing. Close it and retry.";
        }
    }

    private static string CacheLocked(string code, string baseDirectory, string library)
    {
        string sch = Path.Combine(library, SchFile);
        string pcb = Path.Combine(library, PcbFile);
        string receipt = Path.Combine(library, code + ".ready");
        string[] part = FindPart(code, sch, pcb);

        string converter = Path.Combine(baseDirectory, "tools", "npnp", "v3.1.0", "npnp.exe");
        if (part == null && !File.Exists(converter))
            return "The EasyEDA model converter is missing.";

        string staging = Path.Combine(library, "import-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(staging);
        try
        {
            string stagedSch = Path.Combine(staging, SchFile);
            string stagedPcb = Path.Combine(staging, PcbFile);
            if (File.Exists(sch)) File.Copy(sch, stagedSch);
            if (part != null)
            {
                if (NormalizeFootprintLink(stagedSch, part))
                    Publish(stagedSch, sch);
                SaveReceipt(receipt, part);
                return "OK";
            }
            if (File.Exists(pcb)) File.Copy(pcb, stagedPcb);
            File.WriteAllText(Path.Combine(staging, "part.txt"), code + "\r\n", Encoding.ASCII);
            var start = new ProcessStartInfo(converter,
                "altium -i part.txt -o . --name " + LibraryName + " --append --keep-model-logo")
            {
                WorkingDirectory = staging,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            using (var process = Process.Start(start))
            {
                Task<string> output = process.StandardOutput.ReadToEndAsync();
                Task<string> errors = process.StandardError.ReadToEndAsync();
                if (!process.WaitForExit(42000))
                {
                    process.Kill();
                    process.WaitForExit();
                    return "Model download timed out. Select the part again to retry.";
                }
                if (process.ExitCode != 0)
                {
                    File.WriteAllText(Path.Combine(library, "last-import-error.txt"),
                        code + Environment.NewLine + output.Result + errors.Result);
                    return "Could not download the EasyEDA CAD model.";
                }
            }
            part = FindPart(code, stagedSch, stagedPcb);
            if (part == null)
                return "EasyEDA did not return a matching symbol and footprint.";
            NormalizeFootprintLink(stagedSch, part);

            // The new PCB library is a superset, so an interruption before
            // publishing the schematic file leaves existing links usable.
            Publish(stagedPcb, pcb);
            Publish(stagedSch, sch);
            SaveReceipt(receipt, part);
            return "OK";
        }
        finally
        {
            // This directory was created by this invocation under library.
            try { Directory.Delete(staging, true); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private static void Publish(string source, string target)
    {
        if (File.Exists(target)) File.Replace(source, target, null);
        else File.Move(source, target);
    }

    private static void SaveReceipt(string path, string[] model)
    {
        string staging = path + ".tmp";
        File.WriteAllLines(staging, model, MetadataEncoding);
        Publish(staging, path);
    }

    private static string[] FindPart(string code, string sch, string pcb)
    {
        if (!File.Exists(sch) || !File.Exists(pcb)) return null;
        byte[] symbolFile = File.ReadAllBytes(sch);
        if (!IsCompoundFile(symbolFile)) return null;
        string records = Encoding.UTF8.GetString(symbolFile);
        string nameEnding = @"([^|\x00-\x1F]{1,150}__" + code + @")(?=\||\x00)";
        var symbol = Regex.Match(records, @"\|LIBREFERENCE=" + nameEnding, RegexOptions.IgnoreCase);
        var model = Regex.Match(records, @"\|MODELNAME=" + nameEnding + @"\|MODELTYPE=PCBLIB",
            RegexOptions.IgnoreCase);
        if (!symbol.Success || !model.Success) return null;
        byte[] footprintFile = File.ReadAllBytes(pcb);
        if (!IsCompoundFile(footprintFile) ||
            Encoding.UTF8.GetString(footprintFile).IndexOf(model.Groups[1].Value, StringComparison.Ordinal) < 0)
            return null;
        return new[] { symbol.Groups[1].Value, model.Groups[1].Value };
    }

    private static bool IsCompoundFile(byte[] data)
    {
        return data.Length >= 512 && BitConverter.ToUInt64(data, 0) == 0xE11AB1A1E011CFD0UL;
    }

    private static bool NormalizeFootprintLink(string path, string[] part)
    {
        // npnp writes the first model datafile as entry 1. AD20 reads
        // entry 0 and expects separate file name and footprint name fields.
        const uint ReadWriteExclusive = 0x12;
        ICompoundStorage library = null;
        ICompoundStorage symbol = null;
        IStream data = null;
        try
        {
            OpenStorage(path, IntPtr.Zero, ReadWriteExclusive, IntPtr.Zero, 0, out library);
            string storageName = part[0].Substring(0, Math.Min(31, part[0].Length));
            try
            {
                library.OpenStorage(storageName, IntPtr.Zero, ReadWriteExclusive, IntPtr.Zero, 0, out symbol);
            }
            catch (COMException error)
            {
                if (error.ErrorCode != unchecked((int)0x80030002) || storageName.IndexOf(' ') < 0)
                    throw;

                // npnp can replace spaces in the storage name while retaining them in LIBREFERENCE.
                library.OpenStorage(storageName.Replace(' ', '_'), IntPtr.Zero, ReadWriteExclusive,
                    IntPtr.Zero, 0, out symbol);
            }
            symbol.OpenStream("Data", IntPtr.Zero, ReadWriteExclusive, 0, out data);
            System.Runtime.InteropServices.ComTypes.STATSTG status;
            data.Stat(out status, 1);
            byte[] original = new byte[checked((int)status.cbSize)];
            data.Read(original, original.Length, IntPtr.Zero);
            byte[] updated = NormalizeFootprintRecord(original, part[1]);
            if (updated == null) return false;
            data.Seek(0, 0, IntPtr.Zero);
            data.Write(updated, updated.Length, IntPtr.Zero);
            data.SetSize(updated.Length);
            return true;
        }
        catch (COMException error)
        {
            throw new IOException("Could not update the Altium footprint link.", error);
        }
        finally
        {
            if (data != null) Marshal.ReleaseComObject(data);
            if (symbol != null) Marshal.ReleaseComObject(symbol);
            if (library != null) Marshal.ReleaseComObject(library);
        }
    }

    private static byte[] NormalizeFootprintRecord(byte[] original, string model)
    {
        // A byte-preserving encoding keeps other fields in the record intact.
        Encoding bytes = Encoding.GetEncoding(28591);
        string modelField = "|MODELNAME=" + bytes.GetString(Encoding.UTF8.GetBytes(model)) + "|";
        string legacy = "|MODELDATAFILEKIND1=PCBLib|MODELDATAFILEENTITY1=" + PcbFile + "|";
        string native = "|MODELDATAFILE0=" + PcbFile + "|MODELDATAFILEENTITY0=" +
            bytes.GetString(Encoding.UTF8.GetBytes(model)) + "|MODELDATAFILEKIND0=PCBLib|";
        for (int offset = 0; offset <= original.Length - 4;)
        {
            int header = BitConverter.ToInt32(original, offset);
            int length = header & 0x00FFFFFF;
            int start = offset + 4;
            if (length > original.Length - start)
                throw new IOException("Invalid Altium symbol record length.");
            if (header == length && length > 0 && original[start] == (byte)'|')
            {
                string record = bytes.GetString(original, start, length);
                if (record.StartsWith("|RECORD=45|", StringComparison.OrdinalIgnoreCase) &&
                    record.IndexOf(modelField, StringComparison.OrdinalIgnoreCase) >= 0 &&
                    record.Contains(legacy))
                {
                    byte[] replacement = bytes.GetBytes(record.Replace(legacy, native));
                    using (var output = new MemoryStream())
                    {
                        output.Write(original, 0, offset);
                        output.Write(BitConverter.GetBytes(replacement.Length), 0, 4);
                        output.Write(replacement, 0, replacement.Length);
                        output.Write(original, start + length, original.Length - start - length);
                        return output.ToArray();
                    }
                }
            }
            offset = start + length;
        }
        return null;
    }

    [DllImport("ole32.dll", EntryPoint = "StgOpenStorage", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void OpenStorage(string name, IntPtr priority, uint mode,
        IntPtr exclude, uint reserved, out ICompoundStorage storage);

    // First four methods of the Windows IStorage interface, in vtable order.
    [ComImport, Guid("0000000B-0000-0000-C000-000000000046"),
        InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ICompoundStorage
    {
        void CreateStream([MarshalAs(UnmanagedType.LPWStr)] string name, uint mode,
            uint reserved1, uint reserved2, out IStream stream);
        void OpenStream([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr reserved1,
            uint mode, uint reserved2, out IStream stream);
        void CreateStorage([MarshalAs(UnmanagedType.LPWStr)] string name, uint mode,
            uint reserved1, uint reserved2, out ICompoundStorage storage);
        void OpenStorage([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr priority,
            uint mode, IntPtr exclude, uint reserved, out ICompoundStorage storage);
    }
}
