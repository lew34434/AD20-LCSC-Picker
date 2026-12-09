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

        string keyword = Uri.UnescapeDataString(query[0]).Trim();
        string packageFilter = Uri.UnescapeDataString(query[1]).Trim();
        string decoded = keyword.ToUpperInvariant();
        bool exact = decoded.StartsWith("C", StringComparison.Ordinal) && Digits.IsMatch(decoded.Substring(1));
        Match domesticLink = DomesticProductUrl.Match(keyword);
        if (domesticLink.Success)
        {
            List<string> details = TryDomesticProduct(domesticLink.Groups[1].Value, packageFilter);
            return details ?? new List<string> { "OK|Domestic product page unavailable or package does not match." };
        }

        List<string> domestic = TryDomesticSearch(query[0], exact ? decoded : "", packageFilter);
        if (domestic != null) return domestic;
        if (exact)
        {
            domestic = TryDomesticCode(decoded, packageFilter);
            if (domestic != null) return domestic;
        }

        string url = "https://jlcsearch.tscircuit.com/api/search?limit=40&q=" + query[0];
        if (query[1].Length != 0) url += "&package=" + query[1];
        Dictionary<string, object> result;
        try { result = ReadJson(url, 7500); }
        catch (WebException error)
        {
            if (!exact) throw;
            if (error.Response != null) error.Response.Close();
            return SearchEasyEda(decoded, packageFilter);
        }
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

    private static readonly Regex DomesticProductUrl = new Regex(
        @"\Ahttps://item\.szlcsc\.com/([0-9]{1,12})\.html(?:[?#].*)?\z", RegexOptions.IgnoreCase);

    private static List<string> TryDomesticSearch(string encodedKeyword, string exactCode, string packageFilter)
    {
        try
        {
            var request = CatalogRequest("https://so.szlcsc.com/search", 3500, "application/json");
            request.Method = "POST";
            request.ContentType = "application/x-www-form-urlencoded";
            byte[] form = Encoding.ASCII.GetBytes("pn=1&k=" + encodedKeyword + "&sk=" + encodedKeyword);
            request.ContentLength = form.Length;
            using (var stream = request.GetRequestStream()) stream.Write(form, 0, form.Length);
            var response = ParseJson(ReadResponse(request));
            return ParseDomesticSearch(response, exactCode, packageFilter);
        }
        catch (WebException error)
        {
            if (error.Response != null) error.Response.Close();
            return null;
        }
        catch (IOException) { return null; }
        catch (InvalidOperationException) { return null; }
        catch (ArgumentException) { return null; }
    }

    private static List<string> ParseDomesticSearch(Dictionary<string, object> response, string exactCode, string packageFilter)
    {
        if (Field(response, "code", 3) != "200") return null;
        var result = ObjectField(response, "result");
        object records;
        if (result == null || !result.TryGetValue("productRecordList", out records)) return null;
        var products = records as IList;
        if (products == null) return null;

        var lines = new List<string> { "OK" };
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (object row in products)
        {
            var product = row as Dictionary<string, object>;
            string code = Field(product, "productCode", 14).ToUpperInvariant();
            string id = Field(product, "productId", 13);
            string package = Field(product, "encapsulationModel", 80);
            if (!code.StartsWith("C", StringComparison.Ordinal) || !Digits.IsMatch(code.Substring(1)) ||
                !Digits.IsMatch(id) || (exactCode.Length != 0 && code != exactCode) ||
                package.IndexOf(packageFilter, StringComparison.OrdinalIgnoreCase) < 0 || !seen.Add(code))
                continue;
            string model = Field(product, "productModel", 120);
            string stock = Field(product, "smtStockNumber", 13);
            lines.Add(DomesticRow(code, id, model, Field(product, "productGradePlateName", 80),
                package, Field(product, "productName", 450), stock));
            if (lines.Count == 41) break;
        }
        return lines.Count > 1 ? lines : null;
    }

    private static List<string> TryDomesticCode(string code, string packageFilter)
    {
        try
        {
            var response = ReadJson("https://lceda.cn/api/products/" + code + "/components?version=6.5.22", 3500);
            var supplier = ObjectField(ObjectField(response, "result"), "szlcsc");
            string id = Field(supplier, "id", 13);
            if (!Digits.IsMatch(id) || Field(supplier, "number", 13) != code) return null;
            var pageResult = TryDomesticProduct(id, packageFilter, code);
            if (pageResult != null) return pageResult;
            var component = ObjectField(response, "result");
            var symbol = ObjectField(component, "dataStr");
            var footprint = ObjectField(component, "packageDetail");
            if (!HasShapes(symbol) || !HasShapes(ObjectField(footprint, "dataStr"))) return null;
            var parameters = ObjectField(ObjectField(symbol, "head"), "c_para");
            string model = Field(parameters, "Manufacturer Part", 120);
            string package = Field(parameters, "package", 80);
            if (package.Length == 0) package = Field(footprint, "title", 80);
            if (package.IndexOf(packageFilter, StringComparison.OrdinalIgnoreCase) < 0) return null;
            return new List<string> { "OK", DomesticRow(code, id, model,
                Field(parameters, "Manufacturer", 80), package, Field(component, "description", 450), "") };
        }
        catch (WebException error)
        {
            if (error.Response != null) error.Response.Close();
            return null;
        }
        catch (IOException) { return null; }
        catch (InvalidOperationException) { return null; }
        catch (ArgumentException) { return null; }
    }

    private static List<string> TryDomesticProduct(string id, string packageFilter, string expectedCode = "")
    {
        try
        {
            string page = ReadResponse(CatalogRequest(
                "https://item.szlcsc.com/" + id + ".html", 3500, "text/html"));
            string code = DomesticDetailField(page, "商品编号", 13).ToUpperInvariant();
            string package = DomesticDetailField(page, "商品封装", 80);
            if (!code.StartsWith("C", StringComparison.Ordinal) || !Digits.IsMatch(code.Substring(1)) ||
                package.IndexOf(packageFilter, StringComparison.OrdinalIgnoreCase) < 0 ||
                (expectedCode.Length != 0 && code != expectedCode))
                return null;
            return new List<string> { "OK", DomesticRow(code, id,
                DomesticDetailField(page, "商品型号", 120), "", package, "", "") };
        }
        catch (WebException error)
        {
            if (error.Response != null) error.Response.Close();
            return null;
        }
        catch (IOException) { return null; }
        catch (InvalidOperationException) { return null; }
    }

    private static string DomesticDetailField(string page, string label, int limit)
    {
        Match field = Regex.Match(page,
            @"<dt\b[^>]*>\s*" + label + @"\s*</dt>\s*<dd\b[^>]*\btitle=""([^""]*)""",
            RegexOptions.IgnoreCase);
        return CleanField(WebUtility.HtmlDecode(field.Groups[1].Value), limit);
    }

    private static string DomesticRow(string code, string id, string model, string brand,
        string package, string description, string stock)
    {
        return String.Join("|", new[] { code, model.Length == 0 ? code : model, brand, package, "", "",
            "", "", id, description, Digits.IsMatch(stock) ? stock : "", "SZLCSC" });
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
        return ParseJson(ReadResponse(CatalogRequest(url, timeout, "application/json")));
    }

    private static HttpWebRequest CatalogRequest(string url, int timeout, string accept)
    {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
        var request = (HttpWebRequest)WebRequest.Create(url);
        request.Timeout = timeout;
        request.ReadWriteTimeout = 3500;
        request.Accept = accept;
        if (!request.RequestUri.Host.EndsWith(".szlcsc.com", StringComparison.OrdinalIgnoreCase))
            request.UserAgent = "LCSC-Part-Picker-AD20/1.0";
        request.AllowAutoRedirect = false;
        request.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
        return request;
    }

    private static string ReadResponse(HttpWebRequest request)
    {
        using (var response = (HttpWebResponse)request.GetResponse())
        using (var reader = new StreamReader(response.GetResponseStream(), Encoding.UTF8))
        {
            if (response.StatusCode != HttpStatusCode.OK)
                throw new InvalidOperationException("Unexpected catalog response status.");
            var buffer = new char[1000001];
            int length = reader.ReadBlock(buffer, 0, buffer.Length);
            if (length == buffer.Length) throw new InvalidOperationException("Catalog response too large.");
            return new string(buffer, 0, length);
        }
    }

    private static Dictionary<string, object> ParseJson(string json)
    {
        var parser = new JavaScriptSerializer { MaxJsonLength = 1000000, RecursionLimit = 32 };
        return parser.DeserializeObject(json) as Dictionary<string, object>;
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
        return CleanField(Convert.ToString(field, CultureInfo.InvariantCulture), limit);
    }

    private static string CleanField(string value, int limit)
    {

        var cleaned = new StringBuilder(Math.Min(value.Length, limit));
        for (int i = 0; i < value.Length && i < limit; i++)
            cleaned.Append(value[i] == '|' || Char.IsControl(value[i]) ? ' ' : value[i]);
        return cleaned.ToString().Trim();
    }
}
