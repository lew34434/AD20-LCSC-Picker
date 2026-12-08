using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

internal static class LcscCatalog
{
    private static readonly Regex EncodedQuery = new Regex(@"\A(?:[A-Za-z0-9_.~-]|%[0-9A-F]{2})*\z");
    private static readonly Regex Digits = new Regex(@"\A[0-9]{1,12}\z");
    private static readonly Encoding ResultEncoding = new UTF8Encoding(true);

    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length < 2) return 2;
        if (args[0] == "open")
        {
            if (args.Length != 2) return 2;
            Uri url;
            if (!Uri.TryCreate(args[1], UriKind.Absolute, out url) || url.Scheme != "https" ||
                (url.Host != "www.lcsc.com" && url.Host != "item.szlcsc.com"))
                return 2;
            Process.Start(new ProcessStartInfo(url.AbsoluteUri) { UseShellExecute = true });
            return 0;
        }
        bool importing = args[0] == "cache";
        if (importing ? args.Length != 3 : args.Length != 2 || args[0] != "search") return 2;

        string job = Path.GetFullPath(importing ? args[2] : args[1]);
        string cache = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "catalog-cache");
        if (!String.Equals(Path.GetDirectoryName(job), cache, StringComparison.OrdinalIgnoreCase) ||
            !Regex.IsMatch(Path.GetFileName(job), @"\Apart-[0-9]{17}-[0-9]{1,6}\z"))
            return 2;

        string request = job + ".request";
        string result = job + ".result";
        List<string> lines;
        try
        {
            lines = importing
                ? new List<string> { SelectedLibrary.Cache(args[1], AppDomain.CurrentDomain.BaseDirectory) }
                : Search(File.ReadAllLines(request));
        }
        catch (WebException error)
        {
            var response = error.Response as HttpWebResponse;
            if (response == null) lines = new List<string> { "Could not reach JLCSearch. Previous results retained." };
            else
            {
                using (response)
                    lines = new List<string> { "JLCSearch returned HTTP " + (int)response.StatusCode + "." };
            }
        }
        catch (Exception error)
        {
            if (!(error is IOException || error is InvalidOperationException || error is ArgumentException))
                throw;
            lines = new List<string> { "The online catalog response could not be read." };
        }

        string staging = result + ".tmp";
        File.WriteAllLines(staging, lines, ResultEncoding);
        File.Move(staging, result);
        File.Delete(request);
        return 0;
    }

    private static List<string> Search(string[] query)
    {
        if (query.Length != 2 || query[0].Length > 1440 || query[1].Length > 960 ||
            !EncodedQuery.IsMatch(query[0]) || !EncodedQuery.IsMatch(query[1]))
            throw new ArgumentException("Invalid catalog query.");

        string decoded = Uri.UnescapeDataString(query[0]).Trim().ToUpperInvariant();
        bool exact = decoded.StartsWith("C", StringComparison.Ordinal) && Digits.IsMatch(decoded.Substring(1));
        string url = "https://jlcsearch.tscircuit.com/api/search?limit=40&q=" + query[0];
        if (query[1].Length != 0) url += "&package=" + query[1];
        var result = ReadJson(url, 7500);
        object rows;
        if (result == null || !result.TryGetValue("components", out rows) || !(rows is IList))
            throw new InvalidOperationException("Missing catalog results.");

        var lines = new List<string> { "OK" };
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (object row in (IList)rows)
        {
            var part = row as Dictionary<string, object>;
            if (part == null) continue;
            string number = Field(part, "lcsc", 13);
            if (!Digits.IsMatch(number)) continue;
            string code = "C" + number;
            if ((exact && code != decoded) || !seen.Add(code)) continue;
            string mpn = Field(part, "mfr", 120);
            string packageName = Field(part, "package", 80);
            string description = Field(part, "description", 450);
            string stock = Field(part, "stock", 13);
            lines.Add(String.Join("|", new[] { code, mpn.Length == 0 ? code : mpn, "",
                packageName, "", "", "", "", "", description, Digits.IsMatch(stock) ? stock : "" }));
            if (lines.Count == 41) break;
        }
        if (exact && lines.Count == 1)
            return SearchEasyEda(decoded, Uri.UnescapeDataString(query[1]).Trim());
        return lines;
    }

    private static List<string> SearchEasyEda(string code, string packageFilter)
    {
        Dictionary<string, object> response;
        try
        {
            response = ReadJson("https://easyeda.com/api/products/" + code + "/components?version=6.5.22", 4500);
        }
        catch (WebException error)
        {
            using (var http = error.Response as HttpWebResponse)
            {
                if (http == null || http.StatusCode != HttpStatusCode.NotFound)
                    return new List<string> { "JLCSearch had no match. EasyEDA lookup failed. Retry." };
            }
            return new List<string> { "OK|No EasyEDA model: " + code };
        }

        var component = ObjectField(response, "result");
        var supplier = ObjectField(component, "lcsc");
        if (supplier == null) supplier = ObjectField(component, "szlcsc");
        var symbolData = ObjectField(component, "dataStr");
        var package = ObjectField(component, "packageDetail");
        if (!String.Equals(Field(supplier, "number", 13), code, StringComparison.OrdinalIgnoreCase) ||
            !HasShapes(symbolData) || !HasShapes(ObjectField(package, "dataStr")))
            return new List<string> { "OK|No EasyEDA model: " + code };

        var parameters = ObjectField(ObjectField(symbolData, "head"), "c_para");
        string mpn = Field(parameters, "Manufacturer Part", 120);
        if (mpn.Length == 0) mpn = Field(component, "title", 120);
        string packageName = Field(parameters, "package", 80);
        if (packageName.Length == 0) packageName = Field(package, "title", 80);
        if (packageFilter.Length != 0 &&
            packageName.IndexOf(packageFilter, StringComparison.OrdinalIgnoreCase) < 0)
            return new List<string> { "OK|EasyEDA model does not match the package filter" };

        string productId = Field(ObjectField(component, "szlcsc"), "id", 12);
        var lines = new List<string> { "OK" };
        lines.Add(String.Join("|", new[] { code, mpn.Length == 0 ? code : mpn,
            Field(parameters, "Manufacturer", 80), packageName, "", "", "", "",
            Digits.IsMatch(productId) ? productId : "", Field(component, "description", 450), "", "EasyEDA" }));
        return lines;
    }

    private static Dictionary<string, object> ReadJson(string url, int timeout)
    {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
        var request = (HttpWebRequest)WebRequest.Create(url);
        request.Timeout = timeout;
        request.ReadWriteTimeout = 3500;
        request.Accept = "application/json";
        request.UserAgent = "LCSC-Part-Picker-AD20/1.0";
        request.AllowAutoRedirect = false;
        request.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
        using (var response = request.GetResponse())
        using (var reader = new StreamReader(response.GetResponseStream(), Encoding.UTF8))
        {
            var buffer = new char[1000001];
            int length = reader.ReadBlock(buffer, 0, buffer.Length);
            if (length == buffer.Length) throw new InvalidOperationException("Catalog response too large.");
            var parser = new JavaScriptSerializer { MaxJsonLength = 1000000, RecursionLimit = 32 };
            return parser.DeserializeObject(new string(buffer, 0, length)) as Dictionary<string, object>;
        }
    }

    private static Dictionary<string, object> ObjectField(Dictionary<string, object> source, string key)
    {
        object value;
        return source != null && source.TryGetValue(key, out value) ? value as Dictionary<string, object> : null;
    }

    private static bool HasShapes(Dictionary<string, object> source)
    {
        object value;
        if (source == null || !source.TryGetValue("shape", out value)) return false;
        var shapes = value as IList;
        return shapes != null && shapes.Count > 0;
    }

    private static string Field(Dictionary<string, object> part, string key, int limit)
    {
        object field;
        if (part == null || !part.TryGetValue(key, out field) || field == null) return "";
        string value = Convert.ToString(field, CultureInfo.InvariantCulture);
        var cleaned = new StringBuilder(Math.Min(value.Length, limit));
        for (int i = 0; i < value.Length && i < limit; i++)
            cleaned.Append(value[i] == '|' || Char.IsControl(value[i]) ? ' ' : value[i]);
        return cleaned.ToString().Trim();
    }
}
