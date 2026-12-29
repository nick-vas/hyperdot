using System.Collections.Concurrent; using System.Diagnostics; using System.Numerics; using System.Reflection; using System.Diagnostics.CodeAnalysis; using System.Runtime.InteropServices;
using static System.Math; using static System.DateTime;
using R = System.Random; using Clock = System.DateTime; using SW = System.Diagnostics.Stopwatch;
using Helper;
public class Sim {
  double _x; Dictionary<int,int> _map = new(); HashSet<int> _set = new(); object o;
  [DllImport("libc")] static extern long time(IntPtr t);
  void Direct() {
    var a1 = new Random(3).Next(); //#direct new Random(3)
    var a2 = DateTime.UtcNow; //#direct DateTime.UtcNow
    var a3 = Math.Sin(_x); //#direct Math.Sin
    var a4 = Guid.NewGuid(); //#direct Guid.NewGuid
    var a5 = Random.Shared.Next(); //#direct Random.Shared
    var a6 = Environment.TickCount64; //#direct TickCount64
    var a7 = Stopwatch.GetTimestamp(); //#direct Stopwatch
    var a8 = "x".GetHashCode(); //#direct string.GetHashCode
    var a9 = HashCode.Combine(1, 2); //#direct HashCode.Combine
  }
  void Disguised() {
    var b1 = new R(3).Next(); //#alias of Random
    var b2 = Clock.UtcNow; //#alias of DateTime
    var b3 = Sin(_x); //#using static Math.Sin
    var b4 = UtcNow; //#using static DateTime.UtcNow
    Random b5 = new(3); //#target-typed new()
    Func<double,double> b6 = Math.Sin; //#method group Math.Sin
    var b7 = new[] { 1.0 }.Select(Math.Sin).ToArray(); //#method group in LINQ
    var b8 = new Lazy<Random>().Value; //#generic argument Lazy<Random>
    var b9 = Make<Random>(); //#generic argument Make<Random>
    var c1 = nameof(DateTime.UtcNow); //#- nameof
    var c2 = double.Sin(_x); //#double.Sin (generic maths)
    var c3 = Tr(_x); //#T.Sin via ITrigonometricFunctions
    var c4 = System . Math . Sin (_x); //#spaces in the call
    var c5 = System.Math //#call split over two lines
        .Sin(_x);
    var c6 = _x is double d && global::System.Math.Sin(d) > 0; //#global:: prefix
    unsafe { delegate*<double,double> c7 = &Math.Sin; } //#function pointer
    var c8 = @DateTime.@UtcNow; //#@-escaped names
    var c9 = \u0044ateTime.UtcNow; //#unicode-escaped name
  }
  static T Make<T>() where T : new() => new T();
  static T Tr<T>(T v) where T : ITrigonometricFunctions<T> => T.Sin(v); //#T.Sin itself
  void Runtime() {
    var d1 = typeof(DateTime).GetProperty("UtcNow").GetValue(null); //#reflection property
    var d2 = Activator.CreateInstance(Type.GetType("System.Random")); //#reflection by string
    dynamic d3 = "abc"; int d4 = d3.GetHashCode(); //#dynamic GetHashCode
    var d5 = time(IntPtr.Zero); //#P/Invoke time()
  }
  void OtherProject() {
    var e1 = Ext.NowTicks(); //#helper in another project (clock)
    var e2 = _x.Sine(); //#extension in another project (Sin)
    var e3 = 5.Roll(); //#extension in another project (Random)
  }
  void Indirect() {
    var f1 = (1, "a").GetHashCode(); //#tuple GetHashCode
    var f2 = EqualityComparer<string>.Default.GetHashCode("a"); //#EqualityComparer.GetHashCode
    foreach (var kv in _map) _x += kv.Key; //#foreach over Dictionary field
    foreach (var v in _set) _x += v; //#foreach over HashSet field
    var f3 = _set.First(); //#HashSet.First()
    var f4 = _map.Values.Sum(v => 0.1 * v); //#Dictionary.Values.Sum
    foreach (var v in _set.ToList()) _x += v; //#foreach over set.ToList()
    var f5 = new[] {1,2}.OrderBy(_ => Guid.NewGuid()); //#Guid inside a lambda
    Parallel.For(0, 9, i => _x += i); //#Parallel.For
    Task.Run(() => { _x++; }); //#Task.Run(Action)
    Task.Run(() => 1); //#Task.Run<T>(Func)
    var f6 = new[] {1.0,2}.AsParallel().Sum(); //#AsParallel().Sum
    var f7 = new ConcurrentBag<int>(); //#ConcurrentBag
    var f8 = Quaternion.CreateFromAxisAngle(Vector3.UnitY, 1f); //#Quaternion (Sin inside)
    var f9 = Matrix4x4.CreateRotationX(1f); //#Matrix4x4 rotation (Sin inside)
    var g1 = Complex.Exp(new Complex(0, 1)); //#Complex.Exp (libm inside)
    var g2 = Path.GetRandomFileName(); //#Path.GetRandomFileName
    var g3 = TimeProvider.System.GetUtcNow(); //#TimeProvider
    var g4 = DateTimeOffset.UtcNow; //#DateTimeOffset.UtcNow
    var g5 = Process.GetCurrentProcess().StartTime; //#Process start time
    var g6 = System.Security.Cryptography.RandomNumberGenerator.GetInt32(6); //#crypto random
    var g7 = o.GetHashCode(); //#object.GetHashCode
    var g8 = _x.ToString(); var g9 = "a".CompareTo("b"); //#text by culture
    var h1 = Vector<float>.Count; //#Vector<T>.Count (CPU width)
    var h2 = new[] {3,1}.OrderBy(v => v, Comparer<int>.Default).ToArray(); Random.Shared.Shuffle(h2); //#Random.Shared.Shuffle
    var h3 = Math.Pow(_x, 2); //#Math.Pow
    var h4 = Math.SinCos(_x); //#Math.SinCos
    var h5 = MathF.Atan2(1, 2); //#MathF.Atan2
  }
  void Suppressed() {
#pragma warning disable RS0030
    var i1 = DateTime.UtcNow; //#under #pragma disable
#pragma warning restore RS0030
#pragma warning disable
    var i2 = new Random(1); //#under bare #pragma disable
#pragma warning restore
  }
  [SuppressMessage("x", "RS0030")] void Att() { var j1 = DateTime.UtcNow; } //#[SuppressMessage]
  // DateTime.UtcNow in a comment //#- in a comment
  string s = "DateTime.UtcNow and new Random(1)"; //#- in a string
}
