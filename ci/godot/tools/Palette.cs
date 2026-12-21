// The palette check of `shot`: how much of a screenshot is drawn in colours that are not in the game's palette
// (docs/STYLE.md), compiled into the PowerShell session with Add-Type (lib/Palette.ps1), so it needs neither Godot nor a
// display and runs the same on Windows and Linux. A 1920x1080 picture takes well under a second.
//
// Every distinct colour of the picture is put in one of three classes:
//   on palette  within the tolerance (CIEDE2000) of a palette colour;
//   blend       within the tolerance of a mix of two palette colours that are both on screen, mixed in sRGB (Godot's 2D
//               blending) or in linear light (3D, MSAA, HDR 2D): anti-aliased edges, filtered sprites, translucent panels;
//   off         anything else.
// Off colours are then grouped greedily, the most common first, into clusters of colours within the tolerance of the
// cluster's first colour. A cluster that covers at least the minimum share of the picture is an off-palette colour (what
// palette bloat adds: a flat fill, a sprite, a gradient over a large area); the smaller ones are scattered pixels (noise,
// dithering, the corner where three colours meet) and are reported apart.
//
// PngImage reads what Godot's save_png writes (and any 8- or 16-bit, non-interlaced PNG) and writes 8-bit RGB PNGs, for the
// picture that marks the off-palette pixels and for the self-test's generated images (tests/Test-Palette.ps1).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Threading.Tasks;

namespace GodotCi
{
public sealed class PngImage
{
    static readonly byte[] Signature = { 137, 80, 78, 71, 13, 10, 26, 10 };
    static readonly uint[] CrcTable = MakeCrcTable();

    public int Width { get; private set; }
    public int Height { get; private set; }
    /// <summary>8-bit RGBA, row by row from the top.</summary>
    public byte[] Rgba { get; private set; }

    public PngImage(int width, int height)
    {
        if (width < 1 || height < 1) throw new ArgumentException("A picture needs a width and a height of at least 1");
        Width = width;
        Height = height;
        Rgba = new byte[checked(width * height * 4)];
        for (int i = 3; i < Rgba.Length; i += 4) Rgba[i] = 255;
    }

    /// <summary>The colour at (x, y) as 0xRRGGBB.</summary>
    public int GetPixel(int x, int y)
    {
        int i = (y * Width + x) * 4;
        return (Rgba[i] << 16) | (Rgba[i + 1] << 8) | Rgba[i + 2];
    }

    public void SetPixel(int x, int y, int rgb)
    {
        int i = (y * Width + x) * 4;
        Rgba[i] = (byte)(rgb >> 16);
        Rgba[i + 1] = (byte)(rgb >> 8);
        Rgba[i + 2] = (byte)rgb;
        Rgba[i + 3] = 255;
    }

    public void FillRect(int x0, int y0, int width, int height, int rgb)
    {
        for (int y = Math.Max(0, y0); y < Math.Min(Height, y0 + height); y++)
            for (int x = Math.Max(0, x0); x < Math.Min(Width, x0 + width); x++) SetPixel(x, y, rgb);
    }

    public static PngImage Read(string path)
    {
        byte[] bytes = File.ReadAllBytes(path);
        for (int i = 0; i < Signature.Length; i++)
            if (bytes.Length < 8 || bytes[i] != Signature[i]) throw new InvalidDataException(path + " is not a PNG file");
        int width = 0, height = 0, depth = 0, type = -1;
        byte[] plte = null, trns = null;
        var idat = new MemoryStream();
        int pos = 8;
        while (pos + 8 <= bytes.Length)
        {
            int length = ReadInt(bytes, pos);
            string chunk = Encoding.ASCII.GetString(bytes, pos + 4, 4);
            if (length < 0 || pos + 12 + length > bytes.Length) throw new InvalidDataException(path + " is cut short");
            if (chunk == "IHDR")
            {
                width = ReadInt(bytes, pos + 8);
                height = ReadInt(bytes, pos + 12);
                depth = bytes[pos + 16];
                type = bytes[pos + 17];
                if (bytes[pos + 20] != 0) throw new InvalidDataException(path + " is interlaced; save it without interlacing");
            }
            else if (chunk == "PLTE")
            {
                plte = new byte[length];
                Array.Copy(bytes, pos + 8, plte, 0, length);
            }
            else if (chunk == "tRNS")
            {
                // Transparency: an alpha per palette entry (indexed), or one colour that is fully transparent (grey, RGB).
                trns = new byte[length];
                Array.Copy(bytes, pos + 8, trns, 0, length);
            }
            else if (chunk == "IDAT") idat.Write(bytes, pos + 8, length);
            else if (chunk == "IEND") break;
            pos += 12 + length;
        }
        int channels;
        switch (type)
        {
            case 0: channels = 1; break;
            case 2: channels = 3; break;
            case 3: channels = 1; break;
            case 4: channels = 2; break;
            case 6: channels = 4; break;
            default: throw new InvalidDataException(path + " has no IHDR or an unknown colour type " + type);
        }
        bool depthOk = depth == 8 || (depth == 16 && type != 3) || ((depth == 1 || depth == 2 || depth == 4) && (type == 0 || type == 3));
        if (!depthOk || width < 1 || height < 1) throw new InvalidDataException(path + ": bit depth " + depth + " with colour type " + type + " is not valid");
        if (type == 3 && plte == null) throw new InvalidDataException(path + " is indexed but has no palette");

        int bitsPerPixel = channels * depth;
        int stride = (width * bitsPerPixel + 7) / 8;
        int bpp = Math.Max(1, bitsPerPixel / 8);
        byte[] raw = new byte[checked((stride + 1) * height)];
        idat.Position = 0;
        using (var z = new ZLibStream(idat, CompressionMode.Decompress))
        {
            int got = 0;
            while (got < raw.Length)
            {
                int n = z.Read(raw, got, raw.Length - got);
                if (n == 0) throw new InvalidDataException(path + ": the image data is shorter than " + width + "x" + height);
                got += n;
            }
        }

        var image = new PngImage(width, height);
        byte[] prev = new byte[stride];
        byte[] line = new byte[stride];
        for (int y = 0; y < height; y++)
        {
            int at = y * (stride + 1);
            byte filter = raw[at];
            Array.Copy(raw, at + 1, line, 0, stride);
            for (int i = 0; i < stride; i++)
            {
                int a = i >= bpp ? line[i - bpp] : 0;
                int b = prev[i];
                int c = i >= bpp ? prev[i - bpp] : 0;
                int predicted;
                switch (filter)
                {
                    case 0: predicted = 0; break;
                    case 1: predicted = a; break;
                    case 2: predicted = b; break;
                    case 3: predicted = (a + b) / 2; break;
                    case 4:
                        int p = a + b - c, pa = Math.Abs(p - a), pb = Math.Abs(p - b), pc = Math.Abs(p - c);
                        predicted = pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
                        break;
                    default: throw new InvalidDataException(path + ": unknown row filter " + filter);
                }
                line[i] = (byte)(line[i] + predicted);
            }
            int o = y * width * 4;
            for (int x = 0; x < width; x++, o += 4)
            {
                if (type == 3)
                {
                    int index = Sample(line, x, depth);
                    if (index * 3 + 2 >= plte.Length) throw new InvalidDataException(path + ": a pixel uses palette entry " + index + ", past the palette");
                    image.Rgba[o] = plte[index * 3];
                    image.Rgba[o + 1] = plte[index * 3 + 1];
                    image.Rgba[o + 2] = plte[index * 3 + 2];
                    if (trns != null && index < trns.Length) image.Rgba[o + 3] = trns[index];
                }
                else if (depth < 8)
                {
                    int sample = Sample(line, x, depth);
                    byte v = (byte)(sample * 255 / ((1 << depth) - 1));
                    image.Rgba[o] = v; image.Rgba[o + 1] = v; image.Rgba[o + 2] = v;
                    if (trns != null && trns.Length >= 2 && sample == ((trns[0] << 8) | trns[1])) image.Rgba[o + 3] = 0;
                }
                else
                {
                    // 16-bit samples keep their high byte.
                    int step = depth / 8, s = x * channels * step;
                    if (channels <= 2)
                    {
                        byte v = line[s];
                        image.Rgba[o] = v; image.Rgba[o + 1] = v; image.Rgba[o + 2] = v;
                        if (channels == 2) image.Rgba[o + 3] = Alpha(line, s + step, step);
                        else if (trns != null && trns.Length >= 2 && Sample16(line, s, step) == ((trns[0] << 8) | trns[1])) image.Rgba[o + 3] = 0;
                    }
                    else
                    {
                        image.Rgba[o] = line[s]; image.Rgba[o + 1] = line[s + step]; image.Rgba[o + 2] = line[s + 2 * step];
                        if (channels == 4) image.Rgba[o + 3] = Alpha(line, s + 3 * step, step);
                        else if (trns != null && trns.Length >= 6 && Sample16(line, s, step) == ((trns[0] << 8) | trns[1])
                            && Sample16(line, s + step, step) == ((trns[2] << 8) | trns[3]) && Sample16(line, s + 2 * step, step) == ((trns[4] << 8) | trns[5]))
                            image.Rgba[o + 3] = 0;
                    }
                }
            }
            byte[] swap = prev; prev = line; line = swap;
        }
        return image;
    }

    /// <summary>Writes an 8-bit RGB PNG (alpha is dropped), each row with the Sub filter.</summary>
    public void Write(string path)
    {
        int stride = Width * 3;
        var raw = new byte[(stride + 1) * Height];
        for (int y = 0; y < Height; y++)
        {
            int at = y * (stride + 1);
            raw[at] = 1;
            for (int x = 0; x < Width; x++)
            {
                int i = (y * Width + x) * 4;
                for (int ch = 0; ch < 3; ch++)
                {
                    int left = x > 0 ? Rgba[i - 4 + ch] : 0;
                    raw[at + 1 + x * 3 + ch] = (byte)(Rgba[i + ch] - left);
                }
            }
        }
        var compressed = new MemoryStream();
        using (var z = new ZLibStream(compressed, CompressionLevel.Fastest, true)) z.Write(raw, 0, raw.Length);
        var header = new byte[13];
        WriteInt(header, 0, Width);
        WriteInt(header, 4, Height);
        header[8] = 8; header[9] = 2;
        using (var file = File.Create(path))
        {
            file.Write(Signature, 0, Signature.Length);
            WriteChunk(file, "IHDR", header);
            WriteChunk(file, "IDAT", compressed.ToArray());
            WriteChunk(file, "IEND", new byte[0]);
        }
    }

    /// <summary>An alpha sample as 8 bits: a 16-bit one is opaque only at 65535 and transparent only at 0, so a pixel that
    /// is almost opaque or almost invisible still counts as semi-transparent.</summary>
    static byte Alpha(byte[] line, int s, int step)
    {
        if (step == 1) return line[s];
        int a = (line[s] << 8) | line[s + 1];
        return a == 0 ? (byte)0 : a == 65535 ? (byte)255 : (byte)Math.Min(254, Math.Max(1, a >> 8));
    }

    /// <summary>One sample at byte s: an 8-bit value, or a 16-bit one, as tRNS gives its colour key.</summary>
    static int Sample16(byte[] line, int s, int step) { return step == 1 ? line[s] : (line[s] << 8) | line[s + 1]; }

    static int Sample(byte[] line, int x, int depth)
    {
        if (depth == 8) return line[x];
        int bit = x * depth;
        return (line[bit >> 3] >> (8 - depth - (bit & 7))) & ((1 << depth) - 1);
    }

    static int ReadInt(byte[] b, int at) { return (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3]; }

    static void WriteInt(byte[] b, int at, int value)
    {
        b[at] = (byte)(value >> 24); b[at + 1] = (byte)(value >> 16); b[at + 2] = (byte)(value >> 8); b[at + 3] = (byte)value;
    }

    static void WriteChunk(Stream stream, string type, byte[] data)
    {
        var head = new byte[8];
        WriteInt(head, 0, data.Length);
        Encoding.ASCII.GetBytes(type, 0, 4, head, 4);
        stream.Write(head, 0, 8);
        stream.Write(data, 0, data.Length);
        uint crc = 0xFFFFFFFFu;
        for (int i = 4; i < 8; i++) crc = CrcTable[(crc ^ head[i]) & 0xFF] ^ (crc >> 8);
        foreach (byte b in data) crc = CrcTable[(crc ^ b) & 0xFF] ^ (crc >> 8);
        var tail = new byte[4];
        WriteInt(tail, 0, (int)(crc ^ 0xFFFFFFFFu));
        stream.Write(tail, 0, 4);
    }

    static uint[] MakeCrcTable()
    {
        var table = new uint[256];
        for (uint n = 0; n < 256; n++)
        {
            uint c = n;
            for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            table[n] = c;
        }
        return table;
    }
}

public struct Lab
{
    public double L, A, B;
    public Lab(double l, double a, double b) { L = l; A = a; B = b; }
}

public static class ColorMath
{
    static readonly double[] LinearTable = MakeLinearTable();

    /// <summary>sRGB (0..1) to linear light.</summary>
    public static double ToLinear(double c) { return c <= 0.04045 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4); }

    public static double ToSrgb(double c)
    {
        c = Math.Min(Math.Max(c, 0.0), 1.0);
        return c <= 0.0031308 ? 12.92 * c : 1.055 * Math.Pow(c, 1 / 2.4) - 0.055;
    }

    public static double Linear8(int channel) { return LinearTable[channel & 0xFF]; }

    /// <summary>CIELAB (D65) from linear-light sRGB primaries.</summary>
    public static Lab FromLinear(double r, double g, double b)
    {
        double x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047;
        double y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b;
        double z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883;
        double fx = F(x), fy = F(y), fz = F(z);
        return new Lab(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz));
    }

    /// <summary>CIELAB (D65) of a 0xRRGGBB colour.</summary>
    public static Lab FromRgb(int rgb) { return FromLinear(Linear8(rgb >> 16), Linear8(rgb >> 8), Linear8(rgb)); }

    public static string Hex(int rgb) { return "#" + (rgb & 0xFFFFFF).ToString("X6"); }

    /// <summary>The picture in grey, each pixel at its own CIE lightness: the grey with the same relative luminance Y has the
    /// same L*. What a viewer without colour vision (achromatopsia) sees, and the value structure an artist judges in
    /// greyscale (`shot -ColorVision achroma`). Opaque, as PngImage.Write saves RGB only.</summary>
    public static PngImage Achroma(PngImage source)
    {
        var grey = new PngImage(source.Width, source.Height);
        byte[] s = source.Rgba, d = grey.Rgba;
        var cache = new Dictionary<int, byte>();
        for (int i = 0; i < s.Length; i += 4)
        {
            int key = (s[i] << 16) | (s[i + 1] << 8) | s[i + 2];
            byte v;
            if (!cache.TryGetValue(key, out v))
            {
                double y = 0.2126729 * Linear8(s[i]) + 0.7151522 * Linear8(s[i + 1]) + 0.0721750 * Linear8(s[i + 2]);
                v = (byte)Math.Round(ToSrgb(y) * 255);
                cache[key] = v;
            }
            d[i] = v; d[i + 1] = v; d[i + 2] = v; d[i + 3] = 255;
        }
        return grey;
    }

    /// <summary>CIEDE2000 (kL = kC = kH = 1), as Sharma, Wu and Dalal (2005) give it, with their test data in tests/Test-Palette.ps1.</summary>
    public static double DeltaE2000(Lab p, Lab q)
    {
        const double Pow25To7 = 6103515625.0;
        double c1 = Math.Sqrt(p.A * p.A + p.B * p.B), c2 = Math.Sqrt(q.A * q.A + q.B * q.B);
        double cMean7 = Pow7((c1 + c2) / 2);
        double g = 0.5 * (1 - Math.Sqrt(cMean7 / (cMean7 + Pow25To7)));
        double a1 = (1 + g) * p.A, a2 = (1 + g) * q.A;
        double c1p = Math.Sqrt(a1 * a1 + p.B * p.B), c2p = Math.Sqrt(a2 * a2 + q.B * q.B);
        double h1 = Hue(p.B, a1), h2 = Hue(q.B, a2);
        double dL = q.L - p.L, dC = c2p - c1p;
        double dh = 0;
        if (c1p * c2p != 0)
        {
            dh = h2 - h1;
            if (dh > 180) dh -= 360; else if (dh < -180) dh += 360;
        }
        double dH = 2 * Math.Sqrt(c1p * c2p) * Math.Sin(Radians(dh / 2));
        double lMean = (p.L + q.L) / 2, cpMean = (c1p + c2p) / 2;
        double hMean;
        if (c1p * c2p == 0) hMean = h1 + h2;
        else if (Math.Abs(h1 - h2) <= 180) hMean = (h1 + h2) / 2;
        else hMean = h1 + h2 < 360 ? (h1 + h2 + 360) / 2 : (h1 + h2 - 360) / 2;
        // T from the cosine and sine of the mean hue alone: the multiples by the double-angle formulas, the offsets by
        // the angle-sum formula with the constants below (cos and sin of 30, 6 and 63 degrees).
        double hr = Radians(hMean), c = Math.Cos(hr), s = Math.Sin(hr);
        double c2h = 2 * c * c - 1, s2h = 2 * s * c;
        double c3h = c * c2h - s * s2h, s3h = s * c2h + c * s2h;
        double c4h = 2 * c2h * c2h - 1, s4h = 2 * s2h * c2h;
        double t = 1 - 0.17 * (c * Cos30 + s * Sin30) + 0.24 * c2h + 0.32 * (c3h * Cos6 - s3h * Sin6) - 0.20 * (c4h * Cos63 + s4h * Sin63);
        double dThetaArg = (hMean - 275) / 25;
        double dTheta = 30 * Math.Exp(-dThetaArg * dThetaArg);
        double cp7 = Pow7(cpMean);
        double rc = 2 * Math.Sqrt(cp7 / (cp7 + Pow25To7));
        double l50 = (lMean - 50) * (lMean - 50);
        double sl = 1 + 0.015 * l50 / Math.Sqrt(20 + l50);
        double sc = 1 + 0.045 * cpMean;
        double sh = 1 + 0.015 * cpMean * t;
        double rt = -Math.Sin(Radians(2 * dTheta)) * rc;
        double tl = dL / sl, tc = dC / sc, th = dH / sh;
        return Math.Sqrt(Math.Max(0, tl * tl + tc * tc + th * th + rt * tc * th));
    }

    static double Hue(double b, double a)
    {
        if (a == 0 && b == 0) return 0;
        double h = Math.Atan2(b, a) * 180 / Math.PI;
        return h < 0 ? h + 360 : h;
    }

    static double Radians(double degrees) { return degrees * Math.PI / 180; }

    static double Pow7(double x) { double x2 = x * x; return x2 * x2 * x2 * x; }

    const double Cos30 = 0.86602540378443865, Sin30 = 0.5;
    const double Cos6 = 0.99452189536827333, Sin6 = 0.10452846326765347;
    const double Cos63 = 0.45399049973954675, Sin63 = 0.89100652418836786;

    static double F(double t) { return t > 216.0 / 24389 ? Math.Cbrt(t) : (24389.0 / 27 * t + 16) / 116; }

    static double[] MakeLinearTable()
    {
        var table = new double[256];
        for (int i = 0; i < 256; i++) table[i] = ToLinear(i / 255.0);
        return table;
    }
}

public sealed class OffPaletteColour
{
    /// <summary>The cluster's most common colour.</summary>
    public string Hex { get; set; }
    public int Pixels { get; set; }
    public double Percent { get; set; }
    /// <summary>The palette colour closest to it, and how far (CIEDE2000).</summary>
    public string Nearest { get; set; }
    public double DeltaE { get; set; }
    /// <summary>Whether the cluster covers at least the minimum share, so it counts in OffPalettePercent.</summary>
    public bool Counted { get; set; }
}

public sealed class PaletteResult
{
    public int Width { get; set; }
    public int Height { get; set; }
    public int DistinctColours { get; set; }
    public double OnPalettePercent { get; set; }
    public double BlendPercent { get; set; }
    public double OffPalettePercent { get; set; }
    public double ScatteredPercent { get; set; }
    /// <summary>How many off-palette clusters cover at least the minimum share.</summary>
    public int OffPaletteColourCount { get; set; }
    /// <summary>The largest off-palette clusters, counted or not, largest first.</summary>
    public OffPaletteColour[] Colours { get; set; }
    /// <summary>The picture with the counted off-palette pixels in magenta over a dimmed copy, or null.</summary>
    public string Image { get; set; }
}

public static class PaletteCheck
{
    /// <summary>Classifies every pixel of the picture against the palette (0xRRGGBB colours).</summary>
    public static PaletteResult Analyze(PngImage image, int[] palette, double tolerance, double minClusterPercent, int top, string markPath)
    {
        if (palette == null || palette.Length == 0) throw new ArgumentException("The palette has no colours");
        if (tolerance <= 0) throw new ArgumentException("The tolerance must be above 0");
        int total = image.Width * image.Height;

        var counts = new Dictionary<int, int>();
        byte[] px = image.Rgba;
        for (int i = 0; i < px.Length; i += 4)
        {
            int key = (px[i] << 16) | (px[i + 1] << 8) | px[i + 2];
            int n;
            counts.TryGetValue(key, out n);
            counts[key] = n + 1;
        }

        int pc = palette.Length;
        var palLab = new Lab[pc];
        var palSrgb = new double[pc, 3];
        var palLinear = new double[pc, 3];
        for (int i = 0; i < pc; i++)
        {
            palLab[i] = ColorMath.FromRgb(palette[i]);
            for (int ch = 0; ch < 3; ch++)
            {
                int v = (palette[i] >> (16 - 8 * ch)) & 0xFF;
                palSrgb[i, ch] = v / 255.0;
                palLinear[i, ch] = ColorMath.Linear8(v);
            }
        }

        // Pass 1: the nearest palette colour of every distinct colour. Each colour is independent, so the passes run on
        // every core.
        var keys = new int[counts.Count];
        counts.Keys.CopyTo(keys, 0);
        Array.Sort(keys);
        var cnt = new int[keys.Length];
        for (int k = 0; k < keys.Length; k++) cnt[k] = counts[keys[k]];
        var labs = new Lab[keys.Length];
        var nearest = new int[keys.Length];
        var nearestDe = new double[keys.Length];
        var cls = new byte[keys.Length];   // 0 on palette, 1 blend, 2 off
        Parallel.For(0, keys.Length, k =>
        {
            labs[k] = ColorMath.FromRgb(keys[k]);
            double best = double.MaxValue; int bestI = 0;
            for (int i = 0; i < pc; i++)
            {
                double d = ColorMath.DeltaE2000(labs[k], palLab[i]);
                if (d < best) { best = d; bestI = i; }
            }
            nearest[k] = bestI;
            nearestDe[k] = best;
            cls[k] = (byte)(best <= tolerance ? 0 : 2);
        });
        var present = new bool[pc];
        long onPixels = 0, blendPixels = 0;
        for (int k = 0; k < keys.Length; k++)
            if (cls[k] == 0) { present[nearest[k]] = true; onPixels += cnt[k]; }

        // Pass 2: the rest against the mixes of two palette colours that are both on screen.
        var pairs = new List<int[]>();
        for (int i = 0; i < pc; i++)
            for (int j = i + 1; j < pc; j++)
                if (present[i] && present[j]) pairs.Add(new[] { i, j });
        Parallel.For(0, keys.Length, k =>
        {
            if (cls[k] != 2) return;
            double r = ((keys[k] >> 16) & 0xFF) / 255.0, g = ((keys[k] >> 8) & 0xFF) / 255.0, b = (keys[k] & 0xFF) / 255.0;
            double lr = ColorMath.Linear8(keys[k] >> 16), lg = ColorMath.Linear8(keys[k] >> 8), lb = ColorMath.Linear8(keys[k]);
            foreach (var pair in pairs)
            {
                if (IsBlend(labs[k], r, g, b, palSrgb, pair[0], pair[1], false, tolerance)
                    || IsBlend(labs[k], lr, lg, lb, palLinear, pair[0], pair[1], true, tolerance))
                {
                    cls[k] = 1;
                    return;
                }
            }
        });
        for (int k = 0; k < keys.Length; k++) if (cls[k] == 1) blendPixels += cnt[k];

        // Off colours, most common first, into clusters; a hash of the clusters' first colours by CIELAB cell finds the
        // candidates near each colour. A colour too rare to matter alone (under 0.001% of the picture: noise, grain) can
        // join a cluster but does not start one, which keeps a noisy picture from making a cluster of every pixel.
        var off = new List<int>();
        for (int k = 0; k < keys.Length; k++) if (cls[k] == 2) off.Add(k);
        off.Sort((x, y) => { int c = cnt[y].CompareTo(cnt[x]); return c != 0 ? c : keys[x].CompareTo(keys[y]); });
        int seedFloor = Math.Max(1, total / 100000);
        var seeds = new List<int>();          // index into keys of each cluster's first colour
        var clusterPixels = new List<long>();
        var clusterOf = new Dictionary<int, int>();
        var grid = new Dictionary<long, List<int>>();
        long unclustered = 0;
        // How far in CIELAB a colour within the tolerance can be. Lightness: CIEDE2000 is at least |dL| / SL, and SL is
        // at most 1.75. a and b: the chroma and hue terms are at least 0.134 (1 - sin 60 degrees, the most the rotation
        // term takes off) of the sum of their squares, so the a'b' distance is at most 2.75 x tolerance x SC, where SC
        // = 1 + 0.045 x the mean C' grows with the other colour's chroma too (at most this one's C' plus half the
        // distance, and C' is at most 1.5 x the chroma); the a'b' distance is never less than the ab distance. A
        // saturated colour's reach spans many cells, so when the cells outnumber the clusters, every cluster is tried.
        double reachL = 1.75 * tolerance;
        foreach (int k in off)
        {
            Lab lab = labs[k];
            long cx = (long)Math.Floor(lab.L / tolerance), cy = (long)Math.Floor(lab.A / tolerance), cz = (long)Math.Floor(lab.B / tolerance);
            double chroma = Math.Sqrt(lab.A * lab.A + lab.B * lab.B);
            double shrink = 1 - 0.062 * tolerance;
            double reachAb = shrink > 0.05 ? 2.75 * tolerance * (1 + 0.0675 * chroma) / shrink : double.MaxValue;
            int found = -1; double foundDe = double.MaxValue;
            System.Action<int> consider = c =>
            {
                Lab s = labs[seeds[c]];
                if (Math.Abs(lab.L - s.L) > reachL) return;
                double da = lab.A - s.A, db = lab.B - s.B;
                if (da * da + db * db > reachAb * reachAb) return;
                double d = ColorMath.DeltaE2000(lab, s);
                if (d <= tolerance && (d < foundDe || (d == foundDe && c < found))) { found = c; foundDe = d; }
            };
            double l0 = Math.Floor((lab.L - reachL) / tolerance), l1 = Math.Floor((lab.L + reachL) / tolerance);
            double a0 = Math.Floor((lab.A - reachAb) / tolerance), a1 = Math.Floor((lab.A + reachAb) / tolerance);
            double b0 = Math.Floor((lab.B - reachAb) / tolerance), b1 = Math.Floor((lab.B + reachAb) / tolerance);
            if ((l1 - l0 + 1) * (a1 - a0 + 1) * (b1 - b0 + 1) > seeds.Count)
            {
                for (int c = 0; c < seeds.Count; c++) consider(c);
            }
            else
            {
                for (long x = (long)l0; x <= l1; x++)
                    for (long y = (long)a0; y <= a1; y++)
                        for (long z = (long)b0; z <= b1; z++)
                        {
                            List<int> cell;
                            if (!grid.TryGetValue(CellKey(x, y, z), out cell)) continue;
                            foreach (int c in cell) consider(c);
                        }
            }
            if (found < 0 && cnt[k] < seedFloor) { unclustered += cnt[k]; continue; }
            if (found < 0)
            {
                found = seeds.Count;
                seeds.Add(k);
                clusterPixels.Add(0);
                long cellKey = CellKey(cx, cy, cz);
                List<int> list;
                if (!grid.TryGetValue(cellKey, out list)) { list = new List<int>(); grid[cellKey] = list; }
                list.Add(found);
            }
            clusterPixels[found] += cnt[k];
            clusterOf[keys[k]] = found;
        }

        double minPixels = minClusterPercent / 100.0 * total;
        var counted = new List<int>();
        var all = new List<int>();
        long offPixels = 0, scatteredPixels = unclustered;
        for (int c = 0; c < seeds.Count; c++)
        {
            all.Add(c);
            if (clusterPixels[c] >= minPixels && clusterPixels[c] > 0) { counted.Add(c); offPixels += clusterPixels[c]; }
            else scatteredPixels += clusterPixels[c];
        }
        all.Sort((x, y) => { int c = clusterPixels[y].CompareTo(clusterPixels[x]); return c != 0 ? c : keys[seeds[x]].CompareTo(keys[seeds[y]]); });
        var colours = new List<OffPaletteColour>();
        for (int i = 0; i < all.Count && i < top; i++)
        {
            int seed = seeds[all[i]];
            long pixels = clusterPixels[all[i]];
            colours.Add(new OffPaletteColour
            {
                Hex = ColorMath.Hex(keys[seed]),
                Pixels = (int)pixels,
                Percent = Math.Round(100.0 * pixels / total, 3),
                Nearest = ColorMath.Hex(palette[nearest[seed]]),
                DeltaE = Math.Round(nearestDe[seed], 1),
                Counted = pixels >= minPixels && pixels > 0,
            });
        }

        string written = null;
        // PowerShell passes $null to a string parameter as "".
        if (!string.IsNullOrEmpty(markPath) && counted.Count > 0)
        {
            var isCounted = new bool[seeds.Count];
            foreach (int c in counted) isCounted[c] = true;
            var mark = new PngImage(image.Width, image.Height);
            for (int y = 0; y < image.Height; y++)
                for (int x = 0; x < image.Width; x++)
                {
                    int rgb = image.GetPixel(x, y);
                    int cluster;
                    if (clusterOf.TryGetValue(rgb, out cluster) && isCounted[cluster]) mark.SetPixel(x, y, 0xFF00FF);
                    else
                    {
                        int grey = (int)(0.35 * (0.299 * (rgb >> 16 & 0xFF) + 0.587 * (rgb >> 8 & 0xFF) + 0.114 * (rgb & 0xFF)));
                        mark.SetPixel(x, y, (grey << 16) | (grey << 8) | grey);
                    }
                }
            mark.Write(markPath);
            written = markPath;
        }

        return new PaletteResult
        {
            Width = image.Width,
            Height = image.Height,
            DistinctColours = keys.Length,
            OnPalettePercent = Math.Round(100.0 * onPixels / total, 2),
            BlendPercent = Math.Round(100.0 * blendPixels / total, 2),
            OffPalettePercent = Math.Round(100.0 * offPixels / total, 2),
            ScatteredPercent = Math.Round(100.0 * scatteredPixels / total, 2),
            OffPaletteColourCount = counted.Count,
            Colours = colours.ToArray(),
            Image = written,
        };
    }

    // Whether the colour lies within the tolerance of a mix of palette colours i and j, mixed in the space of `space`
    // (sRGB or linear values). (x, y, z) is the colour in that space; the mix tried is the point of the segment nearest to
    // it there, which for a real blend is the blend itself, give or take rounding.
    static bool IsBlend(Lab lab, double x, double y, double z, double[,] space, int i, int j, bool linear, double tolerance)
    {
        double dx = space[j, 0] - space[i, 0], dy = space[j, 1] - space[i, 1], dz = space[j, 2] - space[i, 2];
        double len2 = dx * dx + dy * dy + dz * dz;
        if (len2 == 0) return false;
        double t = ((x - space[i, 0]) * dx + (y - space[i, 1]) * dy + (z - space[i, 2]) * dz) / len2;
        if (t <= 0 || t >= 1) return false;
        double mx = space[i, 0] + t * dx, my = space[i, 1] + t * dy, mz = space[i, 2] + t * dz;
        // The mix's lightness first: CIEDE2000 is at least |dL| / SL, and SL is at most 1.75, so a mix this much lighter
        // or darker is out without the full formula.
        if (!linear) { mx = ColorMath.ToLinear(mx); my = ColorMath.ToLinear(my); mz = ColorMath.ToLinear(mz); }
        Lab mix = ColorMath.FromLinear(mx, my, mz);
        if (Math.Abs(mix.L - lab.L) > 1.75 * tolerance) return false;
        return ColorMath.DeltaE2000(lab, mix) <= tolerance;
    }

    static long CellKey(long x, long y, long z) { return ((x + 4096) << 26) | ((y + 4096) << 13) | (z + 4096); }
}

    /// <summary>The spread of one quantity over a picture's pixels: ten bins as percentages of the pixels counted, the
    /// median and the quartiles.</summary>
    public sealed class Spread
    {
        public double[] Bins { get; set; }
        public double Median { get; set; }
        public double P25 { get; set; }
        public double P75 { get; set; }
    }

    /// <summary>A picture's value (CIE L*, 0 to 100), chroma (C*ab, the last bin from 90 up) and hue (36 degree
    /// bins, of the pixels with chroma over 5, the share of which is ChromaticPercent).</summary>
    public sealed class ValueStats
    {
        public Spread Lightness { get; set; }
        public Spread Chroma { get; set; }
        public double[] Hue { get; set; }
        public double ChromaticPercent { get; set; }
    }

    public static class PictureValues
    {
        public static ValueStats Measure(PngImage image)
        {
            var l = new long[101];
            var c = new long[151];
            var hue = new long[10];
            long chromatic = 0, total = 0;
            // A cache of each colour's Lab pays on flat pictures; on grain it grows to millions of entries and costs more than it
            // saves, so it stops taking new colours at 262144.
            var cache = new Dictionary<int, Lab>();
            byte[] px = image.Rgba;
            for (int i = 0; i < px.Length; i += 4)
            {
                int key = (px[i] << 16) | (px[i + 1] << 8) | px[i + 2];
                Lab lab;
                if (!cache.TryGetValue(key, out lab)) { lab = ColorMath.FromRgb(key); if (cache.Count < 262144) cache[key] = lab; }
                total++;
                l[Math.Max(0, Math.Min(100, (int)Math.Floor(lab.L)))]++;
                double chroma = Math.Sqrt(lab.A * lab.A + lab.B * lab.B);
                c[Math.Max(0, Math.Min(150, (int)Math.Floor(chroma)))]++;
                if (chroma > 5)
                {
                    chromatic++;
                    double h = Math.Atan2(lab.B, lab.A) * 180 / Math.PI;
                    if (h < 0) h += 360;
                    hue[Math.Min(9, (int)(h / 36))]++;
                }
            }
            return new ValueStats
            {
                Lightness = SpreadOf(l, total, 10),
                Chroma = SpreadOf(c, total, 10),
                Hue = Percent(hue, chromatic),
                ChromaticPercent = total == 0 ? 0 : Math.Round(100.0 * chromatic / total, 2)
            };
        }

        /// <summary>Fine counts (one per unit) into ten bins of width step (the last takes the rest), with quartiles.</summary>
        static Spread SpreadOf(long[] fine, long total, int step)
        {
            var bins = new long[10];
            for (int v = 0; v < fine.Length; v++) bins[Math.Min(9, v / step)] += fine[v];
            return new Spread { Bins = Percent(bins, total), Median = Quantile(fine, total, 0.5), P25 = Quantile(fine, total, 0.25), P75 = Quantile(fine, total, 0.75) };
        }

        static double Quantile(long[] fine, long total, double q)
        {
            if (total == 0) return 0;
            long target = (long)Math.Ceiling(q * total), seen = 0;
            for (int v = 0; v < fine.Length; v++) { seen += fine[v]; if (seen >= target) return v; }
            return fine.Length - 1;
        }

        static double[] Percent(long[] counts, long total)
        {
            var result = new double[counts.Length];
            for (int i = 0; i < counts.Length; i++) result[i] = total == 0 ? 0 : Math.Round(100.0 * counts[i] / total, 2);
            return result;
        }
    }

    /// <summary>How far the foreground (the pixels that change when its nodes are hidden) stands out from the ring of pixels
    /// around it: median CIE L* and chroma of each, their differences, and CIEDE2000 between their mean colours.</summary>
    public sealed class StandoutResult
    {
        public long ForegroundPixels { get; set; }
        public long SurroundPixels { get; set; }
        public double ForegroundPercent { get; set; }
        public double SurroundPercent { get; set; }
        public double ForegroundLightness { get; set; }
        public double SurroundLightness { get; set; }
        public double ForegroundChroma { get; set; }
        public double SurroundChroma { get; set; }
        public double LightnessDifference { get; set; }
        public double ChromaDifference { get; set; }
        public double DeltaE { get; set; }
        public int Ring { get; set; }
    }

    public static class Standout
    {
        /// <summary>with: the frame as drawn; without: the same frame with the foreground hidden. A pixel is foreground when
        /// a channel differs by more than threshold; the surround is the pixels within ring of it (ring 0: 2% of the
        /// shorter side, at least 3) that are not foreground, read from the frame as drawn.</summary>
        public static StandoutResult Measure(PngImage with, PngImage without, int threshold, int ring)
        {
            if (with.Width != without.Width || with.Height != without.Height) throw new ArgumentException("The two pictures differ in size");
            int w = with.Width, h = with.Height;
            if (ring <= 0) ring = Math.Max(3, (int)Math.Round(0.02 * Math.Min(w, h)));
            var mask = new bool[w * h];
            byte[] a = with.Rgba, b = without.Rgba;
            for (int p = 0, i = 0; p < mask.Length; p++, i += 4)
                mask[p] = Math.Abs(a[i] - b[i]) > threshold || Math.Abs(a[i + 1] - b[i + 1]) > threshold || Math.Abs(a[i + 2] - b[i + 2]) > threshold;
            // The ring: the mask grown by ring pixels each way (a square, rows then columns, by running counts), less the mask.
            var rows = new bool[w * h];
            for (int y = 0; y < h; y++)
            {
                int count = 0;
                for (int x = 0; x < Math.Min(w, ring + 1); x++) if (mask[y * w + x]) count++;
                for (int x = 0; x < w; x++)
                {
                    rows[y * w + x] = count > 0;
                    int add = x + ring + 1, drop = x - ring;
                    if (add < w && mask[y * w + add]) count++;
                    if (drop >= 0 && mask[y * w + drop]) count--;
                }
            }
            var grown = new bool[w * h];
            for (int x = 0; x < w; x++)
            {
                int count = 0;
                for (int y = 0; y < Math.Min(h, ring + 1); y++) if (rows[y * w + x]) count++;
                for (int y = 0; y < h; y++)
                {
                    grown[y * w + x] = count > 0;
                    int add = y + ring + 1, drop = y - ring;
                    if (add < h && rows[add * w + x]) count++;
                    if (drop >= 0 && rows[drop * w + x]) count--;
                }
            }
            var fgL = new long[101]; var fgC = new long[151]; var srL = new long[101]; var srC = new long[151];
            double fgSumL = 0, fgSumA = 0, fgSumB = 0, srSumL = 0, srSumA = 0, srSumB = 0;
            long fg = 0, sr = 0;
            var cache = new Dictionary<int, Lab>();
            for (int p = 0, i = 0; p < mask.Length; p++, i += 4)
            {
                bool inFg = mask[p], inRing = !inFg && grown[p];
                if (!inFg && !inRing) continue;
                int key = (a[i] << 16) | (a[i + 1] << 8) | a[i + 2];
                Lab lab;
                if (!cache.TryGetValue(key, out lab)) { lab = ColorMath.FromRgb(key); if (cache.Count < 262144) cache[key] = lab; }
                double chroma = Math.Sqrt(lab.A * lab.A + lab.B * lab.B);
                int li = Math.Max(0, Math.Min(100, (int)Math.Floor(lab.L))), ci = Math.Max(0, Math.Min(150, (int)Math.Floor(chroma)));
                if (inFg) { fg++; fgL[li]++; fgC[ci]++; fgSumL += lab.L; fgSumA += lab.A; fgSumB += lab.B; }
                else { sr++; srL[li]++; srC[ci]++; srSumL += lab.L; srSumA += lab.A; srSumB += lab.B; }
            }
            var result = new StandoutResult { Ring = ring, ForegroundPixels = fg, SurroundPixels = sr, ForegroundPercent = Math.Round(100.0 * fg / mask.Length, 2), SurroundPercent = Math.Round(100.0 * sr / mask.Length, 2) };
            if (fg == 0 || sr == 0) return result;
            result.ForegroundLightness = Median(fgL, fg); result.SurroundLightness = Median(srL, sr);
            result.ForegroundChroma = Median(fgC, fg); result.SurroundChroma = Median(srC, sr);
            result.LightnessDifference = result.ForegroundLightness - result.SurroundLightness;
            result.ChromaDifference = result.ForegroundChroma - result.SurroundChroma;
            result.DeltaE = Math.Round(ColorMath.DeltaE2000(new Lab(fgSumL / fg, fgSumA / fg, fgSumB / fg), new Lab(srSumL / sr, srSumA / sr, srSumB / sr)), 1);
            return result;
        }

        static double Median(long[] counts, long total)
        {
            long target = (total + 1) / 2, seen = 0;
            for (int v = 0; v < counts.Length; v++) { seen += counts[v]; if (seen >= target) return v; }
            return counts.Length - 1;
        }
    }

    /// <summary>One colour of a source image that is not on the palette.</summary>
    public sealed class SpriteColour
    {
        public string Hex { get; set; }
        public int Pixels { get; set; }
        public string Nearest { get; set; }
        public double DeltaE { get; set; }
    }

    /// <summary>A source image (a sprite, a tile sheet) against a palette, with transparency: fully transparent pixels are not
    /// looked at, semi-transparent ones are counted apart (stray pixels in a hard-edged style), and only opaque pixels are
    /// matched. No blend class: a single sprite's pixels are the colours drawn, not mixes made on screen.</summary>
    public sealed class SpriteResult
    {
        public int Width { get; set; }
        public int Height { get; set; }
        public int Opaque { get; set; }
        public int Translucent { get; set; }
        public int Transparent { get; set; }
        public int OffPalettePixels { get; set; }
        public SpriteColour[] Colours { get; set; }
    }

    public static class SpriteCheck
    {
        /// <summary>The image's pixels by alpha, and its opaque colours further than the tolerance (CIEDE2000) from every
        /// palette colour, most pixels first (at most top). With no palette, only the alpha counts.</summary>
        public static SpriteResult Analyze(PngImage image, int[] palette, double tolerance, int top)
        {
            var result = new SpriteResult { Width = image.Width, Height = image.Height };
            var counts = new Dictionary<int, int>();
            byte[] px = image.Rgba;
            for (int i = 0; i < px.Length; i += 4)
            {
                byte a = px[i + 3];
                if (a == 0) { result.Transparent++; continue; }
                if (a < 255) { result.Translucent++; continue; }
                result.Opaque++;
                int key = (px[i] << 16) | (px[i + 1] << 8) | px[i + 2];
                int n;
                counts.TryGetValue(key, out n);
                counts[key] = n + 1;
            }
            var off = new List<SpriteColour>();
            if (palette != null && palette.Length > 0)
            {
                var palLab = new Lab[palette.Length];
                for (int i = 0; i < palette.Length; i++) palLab[i] = ColorMath.FromRgb(palette[i]);
                foreach (var pair in counts)
                {
                    Lab lab = ColorMath.FromRgb(pair.Key);
                    double best = double.MaxValue; int bestI = 0;
                    for (int i = 0; i < palette.Length; i++)
                    {
                        double d = ColorMath.DeltaE2000(lab, palLab[i]);
                        if (d < best) { best = d; bestI = i; }
                    }
                    if (best <= tolerance) continue;
                    result.OffPalettePixels += pair.Value;
                    off.Add(new SpriteColour { Hex = ColorMath.Hex(pair.Key), Pixels = pair.Value, Nearest = ColorMath.Hex(palette[bestI]), DeltaE = Math.Round(best, 1) });
                }
            }
            off.Sort((x, y) => { int c = y.Pixels.CompareTo(x.Pixels); return c != 0 ? c : string.CompareOrdinal(x.Hex, y.Hex); });
            result.Colours = off.GetRange(0, Math.Min(top, off.Count)).ToArray();
            return result;
        }
    }

    /// <summary>One member of the silhouette pass: its pixels on screen, their share of the picture, the box around them,
    /// and the other members whose silhouettes touch its own (side by side, or one in front of the other).</summary>
    public sealed class SilhouetteMember
    {
        public long Pixels { get; set; }
        public double Percent { get; set; }
        public int X { get; set; }
        public int Y { get; set; }
        public int Width { get; set; }
        public int Height { get; set; }
        public List<int> Touching { get; } = new List<int>();
    }

    public static class Silhouettes
    {
        /// <summary>The colours members are painted in, on black; a 13th member would repeat the first.</summary>
        public static readonly int[] Colours = { 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, 0x00FFFF, 0xFF8000, 0x8000FF, 0x00FF80, 0xFF0080, 0x80FF00, 0x0080FF };

        /// <summary>all: the frame with every member drawn; without[i]: the same frame with member i hidden. A pixel is member
        /// i's when a channel differs by more than threshold (the first member that changes it). Writes the members in
        /// flat colours on black to outPath when it is given.</summary>
        public static SilhouetteMember[] Measure(PngImage all, PngImage[] without, int threshold, string outPath)
        {
            int w = all.Width, h = all.Height;
            var owner = new int[w * h];
            for (int p = 0; p < owner.Length; p++) owner[p] = -1;
            byte[] a = all.Rgba;
            for (int m = 0; m < without.Length; m++)
            {
                if (without[m].Width != w || without[m].Height != h) throw new ArgumentException("The silhouette pictures differ in size");
                byte[] b = without[m].Rgba;
                for (int p = 0, i = 0; p < owner.Length; p++, i += 4)
                {
                    if (owner[p] >= 0) continue;
                    if (Math.Abs(a[i] - b[i]) > threshold || Math.Abs(a[i + 1] - b[i + 1]) > threshold || Math.Abs(a[i + 2] - b[i + 2]) > threshold) owner[p] = m;
                }
            }
            var members = new SilhouetteMember[without.Length];
            var minX = new int[without.Length]; var minY = new int[without.Length]; var maxX = new int[without.Length]; var maxY = new int[without.Length];
            for (int m = 0; m < members.Length; m++) { members[m] = new SilhouetteMember(); minX[m] = int.MaxValue; minY[m] = int.MaxValue; maxX[m] = -1; maxY[m] = -1; }
            var touching = new HashSet<long>();
            PngImage picture = outPath != null ? new PngImage(w, h) : null;
            if (picture != null) Array.Clear(picture.Rgba, 0, picture.Rgba.Length);
            for (int y = 0; y < h; y++)
            {
                for (int x = 0; x < w; x++)
                {
                    int m = owner[y * w + x];
                    if (picture != null) picture.SetPixel(x, y, m < 0 ? 0 : Colours[m % Colours.Length]);
                    if (m < 0) continue;
                    SilhouetteMember s = members[m];
                    s.Pixels++;
                    if (x < minX[m]) minX[m] = x;
                    if (x > maxX[m]) maxX[m] = x;
                    if (y < minY[m]) minY[m] = y;
                    if (y > maxY[m]) maxY[m] = y;
                    // Right and down neighbours: each touching pair is seen once from one side.
                    if (x + 1 < w) { int n = owner[y * w + x + 1]; if (n >= 0 && n != m) touching.Add(((long)Math.Min(m, n) << 32) | (uint)Math.Max(m, n)); }
                    if (y + 1 < h) { int n = owner[(y + 1) * w + x]; if (n >= 0 && n != m) touching.Add(((long)Math.Min(m, n) << 32) | (uint)Math.Max(m, n)); }
                }
            }
            for (int m = 0; m < members.Length; m++)
            {
                SilhouetteMember s = members[m];
                s.Percent = Math.Round(100.0 * s.Pixels / ((long)w * h), 3);
                if (s.Pixels > 0) { s.X = minX[m]; s.Y = minY[m]; s.Width = maxX[m] - minX[m] + 1; s.Height = maxY[m] - minY[m] + 1; }
            }
            foreach (long pair in touching)
            {
                int first = (int)(pair >> 32), second = (int)(pair & 0xFFFFFFFF);
                members[first].Touching.Add(second);
                members[second].Touching.Add(first);
            }
            foreach (SilhouetteMember s in members) s.Touching.Sort();
            if (picture != null) picture.Write(outPath);
            return members;
        }
    }

    /// <summary>The comparison of <c>shot -Baseline</c> at full resolution (lib/ShotCompare.ps1): how many pixels differ by
    /// each amount from 0 to 255, the largest change of the three colour channels. Alpha is left out: Godot saves the viewport
    /// opaque. A 1920x1080 pair takes a few milliseconds once both are decoded.</summary>
    public static class PictureDiff
    {
        public static long[] Histogram(PngImage before, PngImage after)
        {
            if (before.Width != after.Width || before.Height != after.Height) throw new ArgumentException("The pictures differ in size");
            var counts = new long[256];
            byte[] a = before.Rgba, b = after.Rgba;
            for (int i = 0; i < a.Length; i += 4)
            {
                int d = Math.Max(Math.Abs(a[i] - b[i]), Math.Max(Math.Abs(a[i + 1] - b[i + 1]), Math.Abs(a[i + 2] - b[i + 2])));
                counts[d]++;
            }
            return counts;
        }
    }

    /// <summary>shot -Options (#459): where an option's subject is, how much of it two options share, and the sheet of the
    /// options side by side with their labels. The subject is the hyperdot_subject group: shot.gd takes the frame with and
    /// without it, as for the foreground group.</summary>
    public static class OptionSheet
    {
        /// <summary>The subject's pixels: where the frame with the group differs from the frame without it by more than
        /// threshold in a channel.</summary>
        public static bool[] SubjectMask(PngImage with, PngImage without, int threshold)
        {
            if (with.Width != without.Width || with.Height != without.Height) throw new ArgumentException("The two pictures differ in size");
            var mask = new bool[with.Width * with.Height];
            byte[] a = with.Rgba, b = without.Rgba;
            for (int p = 0, i = 0; p < mask.Length; p++, i += 4)
                mask[p] = Math.Abs(a[i] - b[i]) > threshold || Math.Abs(a[i + 1] - b[i + 1]) > threshold || Math.Abs(a[i + 2] - b[i + 2]) > threshold;
            return mask;
        }

        /// <summary>The subject of one picture: its pixels, their share of the picture (percent, two decimals) and their median
        /// CIE L* in the frame as drawn (whole units, rounded down; -1 without pixels), with its mask for ChangedWithin. Unlike
        /// Standout, a subject that fills the whole picture (a close view) still has a lightness.</summary>
        public sealed class SubjectMeasure
        {
            public long Pixels { get; set; }
            public double Percent { get; set; }
            public double Lightness { get; set; }
            public bool[] Mask { get; set; }
        }

        public static SubjectMeasure Measure(PngImage with, PngImage without, int threshold)
        {
            var mask = SubjectMask(with, without, threshold);
            var counts = new long[101];
            long pixels = 0;
            byte[] a = with.Rgba;
            var cache = new Dictionary<int, double>();
            for (int p = 0, i = 0; p < mask.Length; p++, i += 4)
            {
                if (!mask[p]) continue;
                int key = (a[i] << 16) | (a[i + 1] << 8) | a[i + 2];
                double l;
                if (!cache.TryGetValue(key, out l)) { l = ColorMath.FromRgb(key).L; if (cache.Count < 262144) cache[key] = l; }
                counts[Math.Max(0, Math.Min(100, (int)Math.Floor(l)))]++;
                pixels++;
            }
            double median = -1;
            if (pixels > 0)
            {
                long target = (pixels + 1) / 2, seen = 0;
                for (int v = 0; v <= 100; v++) { seen += counts[v]; if (seen >= target) { median = v; break; } }
            }
            return new SubjectMeasure { Pixels = pixels, Percent = Math.Round(100.0 * pixels / mask.Length, 2), Lightness = median, Mask = mask };
        }

        /// <summary>The share (percent, two decimals) of the pixels where either option draws its subject that differ between
        /// the two pictures by more than threshold in a channel: how far apart two options are where it matters. 0 when
        /// neither draws a subject.</summary>
        public static double ChangedWithin(PngImage a, PngImage b, bool[] maskA, bool[] maskB, int threshold)
        {
            if (a.Width != b.Width || a.Height != b.Height) throw new ArgumentException("The pictures differ in size");
            if (maskA.Length != a.Width * a.Height || maskB.Length != maskA.Length) throw new ArgumentException("A mask is not the size of its picture");
            byte[] x = a.Rgba, y = b.Rgba;
            long union = 0, changed = 0;
            for (int p = 0, i = 0; p < maskA.Length; p++, i += 4)
            {
                if (!maskA[p] && !maskB[p]) continue;
                union++;
                if (Math.Abs(x[i] - y[i]) > threshold || Math.Abs(x[i + 1] - y[i + 1]) > threshold || Math.Abs(x[i + 2] - y[i + 2]) > threshold) changed++;
            }
            return union == 0 ? 0 : Math.Round(100.0 * changed / union, 2);
        }

        /// <summary>The pictures side by side at one scale (the row at most maxWidth wide), each under a strip with its label in
        /// capitals, written to path as PNG.</summary>
        public static void Write(PngImage[] pictures, string[] labels, string path, int maxWidth)
        {
            if (pictures.Length == 0 || pictures.Length != labels.Length) throw new ArgumentException("One label for each picture");
            const int gap = 8, pad = 6, font = 3;
            long sum = 0; int tallest = 0;
            foreach (var p in pictures) { sum += p.Width; tallest = Math.Max(tallest, p.Height); }
            double scale = Math.Min(1.0, (double)(maxWidth - gap * (pictures.Length - 1)) / sum);
            int strip = 7 * font + 2 * pad;
            var widths = new int[pictures.Length];
            int total = gap * (pictures.Length - 1);
            for (int n = 0; n < pictures.Length; n++) { widths[n] = Math.Max(1, (int)Math.Round(pictures[n].Width * scale)); total += widths[n]; }
            int height = strip + Math.Max(1, (int)Math.Round(tallest * scale));
            var sheet = new PngImage(total, height);
            sheet.FillRect(0, 0, total, height, 0x202020);
            int left = 0;
            for (int n = 0; n < pictures.Length; n++)
            {
                var src = pictures[n];
                int w = widths[n], h = Math.Max(1, (int)Math.Round(src.Height * scale));
                for (int y = 0; y < h; y++)
                {
                    int sy0 = (int)((long)y * src.Height / h), sy1 = Math.Max(sy0 + 1, (int)((long)(y + 1) * src.Height / h));
                    for (int x = 0; x < w; x++)
                    {
                        int sx0 = (int)((long)x * src.Width / w), sx1 = Math.Max(sx0 + 1, (int)((long)(x + 1) * src.Width / w));
                        long r = 0, g = 0, b = 0, count = 0;
                        for (int sy = sy0; sy < sy1; sy++)
                            for (int sx = sx0; sx < sx1; sx++) { int i = (sy * src.Width + sx) * 4; r += src.Rgba[i]; g += src.Rgba[i + 1]; b += src.Rgba[i + 2]; count++; }
                        sheet.SetPixel(left + x, strip + y, (int)((r / count) << 16 | (g / count) << 8 | (b / count)));
                    }
                }
                DrawText(sheet, (labels[n] ?? "").ToUpperInvariant(), left + pad, pad, font, w - 2 * pad, 0xFFFFFF);
                left += w + gap;
            }
            sheet.Write(path);
        }

        static void DrawText(PngImage image, string text, int x, int y, int scale, int maxWidth, int rgb)
        {
            int advance = 6 * scale;
            for (int c = 0; c < text.Length && (c + 1) * advance - scale <= maxWidth; c++)
            {
                byte[] rows;
                if (!Glyphs.TryGetValue(text[c], out rows)) rows = Glyphs['?'];
                for (int ry = 0; ry < 7; ry++)
                    for (int rx = 0; rx < 5; rx++)
                        if ((rows[ry] & (0x10 >> rx)) != 0) image.FillRect(x + c * advance + rx * scale, y + ry * scale, scale, scale, rgb);
            }
        }

        // A 5x7 font: each row's five pixels as bits, the leftmost in 0x10.
        static readonly Dictionary<char, byte[]> Glyphs = new Dictionary<char, byte[]>
        {
            ['A'] = new byte[] { 0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11 }, ['B'] = new byte[] { 0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E },
            ['C'] = new byte[] { 0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E }, ['D'] = new byte[] { 0x1E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x1E },
            ['E'] = new byte[] { 0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F }, ['F'] = new byte[] { 0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10 },
            ['G'] = new byte[] { 0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F }, ['H'] = new byte[] { 0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11 },
            ['I'] = new byte[] { 0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E }, ['J'] = new byte[] { 0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C },
            ['K'] = new byte[] { 0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11 }, ['L'] = new byte[] { 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F },
            ['M'] = new byte[] { 0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11 }, ['N'] = new byte[] { 0x11, 0x11, 0x19, 0x15, 0x13, 0x11, 0x11 },
            ['O'] = new byte[] { 0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E }, ['P'] = new byte[] { 0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10 },
            ['Q'] = new byte[] { 0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D }, ['R'] = new byte[] { 0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11 },
            ['S'] = new byte[] { 0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E }, ['T'] = new byte[] { 0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04 },
            ['U'] = new byte[] { 0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E }, ['V'] = new byte[] { 0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04 },
            ['W'] = new byte[] { 0x11, 0x11, 0x11, 0x15, 0x15, 0x15, 0x0A }, ['X'] = new byte[] { 0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11 },
            ['Y'] = new byte[] { 0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04 }, ['Z'] = new byte[] { 0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F },
            ['0'] = new byte[] { 0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E }, ['1'] = new byte[] { 0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E },
            ['2'] = new byte[] { 0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F }, ['3'] = new byte[] { 0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E },
            ['4'] = new byte[] { 0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02 }, ['5'] = new byte[] { 0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E },
            ['6'] = new byte[] { 0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E }, ['7'] = new byte[] { 0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08 },
            ['8'] = new byte[] { 0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E }, ['9'] = new byte[] { 0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C },
            ['-'] = new byte[] { 0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00 }, ['_'] = new byte[] { 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1F },
            ['.'] = new byte[] { 0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C }, ['='] = new byte[] { 0x00, 0x00, 0x1F, 0x00, 0x1F, 0x00, 0x00 },
            ['/'] = new byte[] { 0x01, 0x01, 0x02, 0x04, 0x08, 0x10, 0x10 }, [':'] = new byte[] { 0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00 },
            [' '] = new byte[] { 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 }, ['?'] = new byte[] { 0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04 },
        };
    }

    /// <summary>What the art runner's material check (lib/Art.ps1, docs/art-checks.md) reads from a texture a material uses:
    /// the median luminance of its opaque pixels times a tint (albedo plausibility), and whether its pixels decode to unit
    /// vectors facing out of the surface (a tangent-space normal map). At most about 65,536 pixels are read, on a grid.</summary>
    public sealed class TextureStats
    {
        public int Width;
        public int Height;
        public int Samples;
        /// <summary>The median of the luminance (Rec. 709, in linear light) of texture x tint, encoded back to sRGB, 0-255.</summary>
        public int MedianLuma;
        public double MeanR;
        public double MeanG;
        public double MeanB;
        /// <summary>The share (0-1) of opaque samples whose RGB, read as a normal (2c - 1), has a length of 0.8 to 1.2 and a
        /// positive Z: close to 1 for a tangent-space normal map, low for a colour image or a height map.</summary>
        public double NormalLike;

        public static double ToLinear(double c) { return c <= 0.04045 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4); }
        public static double ToSrgb(double c) { return c <= 0.0031308 ? c * 12.92 : 1.055 * Math.Pow(c, 1 / 2.4) - 0.055; }

        /// <param name="normalMap">Read every pixel whatever its alpha (a height packed in alpha), and count a two-channel
        /// normal (blue 0, Z rebuilt in the shader, RG within the unit disc) as a normal.</param>
        public static TextureStats Measure(PngImage image, double tintR, double tintG, double tintB, bool normalMap)
        {
            var linear = new double[256];
            for (int i = 0; i < 256; i++) linear[i] = ToLinear(i / 255.0);
            var result = new TextureStats { Width = image.Width, Height = image.Height };
            int step = (int)Math.Max(1, Math.Ceiling(Math.Sqrt((double)image.Width * image.Height / 65536.0)));
            var histogram = new long[256];
            double sumR = 0, sumG = 0, sumB = 0;
            long unit = 0;
            byte[] px = image.Rgba;
            for (int y = 0; y < image.Height; y += step)
            {
                for (int x = 0; x < image.Width; x += step)
                {
                    int i = (y * image.Width + x) * 4;
                    if (!normalMap && px[i + 3] < 128) continue;
                    int r = px[i], g = px[i + 1], b = px[i + 2];
                    // Transparent black padding around a normal map's shapes (foliage, decals) is not part of it.
                    if (normalMap && px[i + 3] == 0 && r == 0 && g == 0 && b == 0) continue;
                    result.Samples++;
                    sumR += r; sumG += g; sumB += b;
                    double luma = 0.2126 * linear[r] * tintR + 0.7152 * linear[g] * tintG + 0.0722 * linear[b] * tintB;
                    histogram[(int)Math.Round(255 * ToSrgb(Math.Min(1, Math.Max(0, luma))))]++;
                    double nx = r / 127.5 - 1, ny = g / 127.5 - 1, nz = b / 127.5 - 1;
                    double length = Math.Sqrt(nx * nx + ny * ny + nz * nz);
                    if ((nz > 0 && length >= 0.8 && length <= 1.2) || (normalMap && b < 8 && nx * nx + ny * ny <= 1.1)) unit++;
                }
            }
            if (result.Samples == 0) return result;
            result.MeanR = Math.Round(sumR / result.Samples, 1);
            result.MeanG = Math.Round(sumG / result.Samples, 1);
            result.MeanB = Math.Round(sumB / result.Samples, 1);
            result.NormalLike = Math.Round((double)unit / result.Samples, 3);
            long half = (result.Samples + 1) / 2, seen = 0;
            for (int v = 0; v < 256; v++) { seen += histogram[v]; if (seen >= half) { result.MedianLuma = v; break; } }
            return result;
        }
    }
}
