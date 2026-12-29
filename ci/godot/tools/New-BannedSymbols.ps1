# Writes BannedSymbols.txt from what the .NET and Godot assemblies hold, so every overload is listed and no name is misspelt.
# Rotations and the like are not named here: the script reads the compiled code and lists every one that calls the C library's maths.
param([string]$GodotSharp, [string]$Out)
Set-StrictMode -Version 3.0; $ErrorActionPreference = 'Stop'
function Get-TypeId([type]$T) {
    if ($T.IsGenericParameter) { return $(if ($T.DeclaringMethod) { '``' } else { '`' }) + $T.GenericParameterPosition }
    if ($T.IsByRef) { return "$(Get-TypeId $T.GetElementType())@" }
    if ($T.IsArray) { return "$(Get-TypeId $T.GetElementType())[]" }
    if ($T.IsGenericType) { $d = $T.GetGenericTypeDefinition(); return ($d.FullName -replace '`\d+$' -replace '\+', '.') + '{' + (@($T.GetGenericArguments() | ForEach-Object { Get-TypeId $_ }) -join ',') + '}' }
    return $T.FullName -replace '\+', '.'
}
function Get-MemberId($M) {
    $type = $M.DeclaringType.FullName -replace '\+', '.'
    if ($M -is [System.Reflection.PropertyInfo]) { return "P:$type.$($M.Name)" }
    $name = if ($M.Name -eq '.ctor') { '#ctor' } else { $M.Name }
    $generic = if ($M.IsGenericMethodDefinition) { "``````````$($M.GetGenericArguments().Count)" -replace '^`+', '``' } else { '' }
    $p = @($M.GetParameters() | ForEach-Object { Get-TypeId $_.ParameterType }) -join ','
    return "M:$type.$name$generic$(if ($p) { "($p)" })"
}
$libm = 'Sin','Cos','Tan','SinCos','Asin','Acos','Atan','Atan2','Sinh','Cosh','Tanh','Asinh','Acosh','Atanh','Exp','Log','Log2','Log10','Pow','Cbrt','SinPi','CosPi','TanPi','AsinPi','AcosPi','AtanPi','Atan2Pi','SinCosPi','Exp2','Exp10','ExpM1','Exp2M1','Exp10M1','LogP1','Log2P1','Log10P1','Hypot','RootN'
$random = 'comes from a generator whose state is not saved: use a seeded one and keep its state in the simulation''s state'
$clock = 'reads the clock: count ticks'
$threads = 'the order threads finish in is not fixed'
$hash = 'can differ in every process: compute a hash of your own from the values, such as FNV-1a'
$math = 'comes from the C library and can differ in the last bit on another system: use integers, a table or fixed-point'
$hidden = 'reaches calls this check cannot see: name the type or method in the code'
$native = 'is native code, which this check cannot see into and which can differ on another system'
$rows = [System.Collections.Generic.List[string]]::new()
$find = { param($T, [string[]]$Names) @($T.GetMembers('Public,Static,Instance,DeclaredOnly') | Where-Object { $_.Name -cin $Names -and $_.MemberType -in 'Method', 'Property' }) }
$type = { param($Name, $Why) if (-not [type]::GetType("$Name, System.Private.CoreLib") -and -not ([System.AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetType($Name) })) { throw "no type $Name" }; $rows.Add("T:$Name;$Why") }
$need = { param([type]$T, [string[]]$Names, $Why)
    foreach ($name in $Names) { $found = & $find $T $name; if (-not $found) { throw "no member $T.$name" }; foreach ($m in $found) { $rows.Add("$(Get-MemberId $m);$Why") } } }

# Whether a method's compiled code reaches a function of $libm in Math or MathF, through other methods of the same vector types.
$ops = @{}; foreach ($field in [System.Reflection.Emit.OpCodes].GetFields('Public,Static')) { $op = $field.GetValue($null); $ops[[int]$op.Value -band 0xFFFF] = $op }
$known = @{}
function Get-CalledMethod($M) {
    $body = $M.GetMethodBody(); if (-not $body) { return }
    $il = $body.GetILAsByteArray(); $i = 0
    $ofType = if ($M.DeclaringType.IsGenericType) { $M.DeclaringType.GetGenericArguments() }; $ofMethod = if ($M.IsGenericMethod) { $M.GetGenericArguments() }
    while ($i -lt $il.Length) {
        $code = [int]$il[$i++]; if ($code -eq 0xFE) { $code = 0xFE00 + $il[$i++] }
        $operand = "$($ops[$code].OperandType)"
        if ($operand -eq 'InlineMethod') { $M.Module.ResolveMethod([BitConverter]::ToInt32($il, $i), $ofType, $ofMethod) }
        $i += switch ($operand) {
            'InlineNone' { 0 } { $_ -in 'ShortInlineI', 'ShortInlineVar', 'ShortInlineBrTarget' } { 1 } 'InlineVar' { 2 }
            { $_ -in 'InlineI8', 'InlineR' } { 8 } 'InlineSwitch' { 4 + 4 * [BitConverter]::ToInt32($il, $i) } default { 4 }
        }
    }
}
function Test-CallsLibm($M) {
    $key = "$($M.Module.ModuleVersionId) $($M.MetadataToken)"
    if ($known.ContainsKey($key)) { return $known[$key] }
    $known[$key] = $false       # a method that calls itself
    $owner = $M.DeclaringType
    if ($owner -and $owner.FullName -in 'System.Math', 'System.MathF', 'System.Double', 'System.Single') { $known[$key] = $M.Name -cin $libm }
    elseif ($owner -and $owner.Namespace -in 'System.Numerics', 'Godot') { foreach ($called in @(Get-CalledMethod $M)) { if (Test-CallsLibm $called) { $known[$key] = $true; break } } }
    return $known[$key]
}
# Every method, property and constructor of a type that does, and those with such a name of their own.
$maths = { param([type[]]$Types)
    foreach ($t in $Types) {
        $properties = @{}; foreach ($p in $t.GetProperties('Public,Static,Instance,DeclaredOnly')) { foreach ($a in $p.GetAccessors()) { $properties[$a.Name] = $p } }
        foreach ($m in @($t.GetMethods('Public,Static,Instance,DeclaredOnly')) + @($t.GetConstructors())) {
            if ($m.Name -cin $libm -or (Test-CallsLibm $m)) { $rows.Add("$(Get-MemberId $(if ($properties.ContainsKey($m.Name)) { $properties[$m.Name] } else { $m }));$math") }
        }
    } }
[void][System.Timers.Timer]; [void][System.Linq.ParallelEnumerable]; [void][System.Diagnostics.Process]; [void][System.Collections.Concurrent.ConcurrentBag[int]]; [void][System.Threading.Tasks.Parallel]; [void][System.Runtime.InteropServices.LibraryImportAttribute]
& $type 'System.Random' $random
& $type 'System.Security.Cryptography.RandomNumberGenerator' $random
& $need ([guid]) @('NewGuid', 'CreateVersion7') $random
& $need ([System.IO.Path]) @('GetRandomFileName', 'GetTempFileName') $random
& $need ([datetime]) @('Now', 'UtcNow', 'Today') $clock
& $need ([datetimeoffset]) @('Now', 'UtcNow') $clock
& $need ([environment]) @('TickCount', 'TickCount64') $clock
foreach ($t in 'System.TimeProvider', 'System.Diagnostics.Stopwatch', 'System.Diagnostics.Process') { & $type $t $clock }
foreach ($t in 'System.Threading.Thread', 'System.Threading.ThreadPool', 'System.Threading.Tasks.Parallel', 'System.Linq.ParallelEnumerable', 'System.Collections.Concurrent.ConcurrentBag`1') { & $type $t $threads }
& $need ([System.Threading.Tasks.Task]) @('Run') $threads
foreach ($t in 'System.Threading.Tasks.TaskFactory', 'System.Threading.Tasks.TaskFactory`1') { & $type $t $threads }
& $need ([System.Threading.Tasks.Task]) @('Delay') $clock
foreach ($t in 'System.Threading.Timer', 'System.Threading.PeriodicTimer', 'System.Timers.Timer') { & $type $t $clock }
& $type 'System.HashCode' $hash
foreach ($t in [object], [string], [StringComparer], [System.Runtime.CompilerServices.RuntimeHelpers], [System.Collections.Generic.EqualityComparer`1], [System.Collections.Generic.IEqualityComparer`1]) { & $need $t @('GetHashCode') $hash }
& $type 'System.Activator' $hidden
& $need ([System.Reflection.MethodBase]) @('Invoke') $hidden
& $need ([System.Reflection.PropertyInfo]) @('GetValue') $hidden
& $need ([System.Reflection.FieldInfo]) @('GetValue') $hidden
foreach ($t in 'DllImportAttribute', 'LibraryImportAttribute') { & $type "System.Runtime.InteropServices.$t" $native }
& $maths @([math], [mathf], [double], [single], [System.Numerics.Vector2], [System.Numerics.Vector3], [System.Numerics.Vector4], [System.Numerics.Matrix3x2], [System.Numerics.Matrix4x4], [System.Numerics.Quaternion])
# These two go through the processor's vector registers, where the compiled code does not name Math.
foreach ($t in [System.Numerics.Quaternion], [System.Numerics.Matrix4x4]) { & $need $t @('CreateFromYawPitchRoll') $math }
foreach ($t in 'Trigonometric', 'Hyperbolic', 'Exponential', 'Logarithmic', 'Power') { & $type "System.Numerics.I$($t)Functions``1" $math }
& $type 'System.Numerics.Complex' $math
& $type 'System.Numerics.Vector`1' 'has another width on another processor'
$plain = @($rows | Select-Object -Unique).Count
if ($GodotSharp) {
    $a = [System.Reflection.Assembly]::LoadFrom($GodotSharp)
    $g = { param($N) $t = $a.GetType("Godot.$N"); if (-not $t) { throw "no Godot.$N" }; $t }
    & $need (& $g 'GD') @('Randf', 'Randi', 'RandRange', 'Randfn', 'Randomize') $random
    & $need (& $g 'RandomNumberGenerator') @('Randomize') $random
    & $need (& $g 'Collections.Array') @('Shuffle', 'PickRandom') $random
    & $need (& $g 'Collections.Array`1') @('Shuffle', 'PickRandom') $random
    & $need (& $g 'Time') @((& $g 'Time').GetMethods('Public,Static') | Where-Object { $_.Name -match '^Get(Ticks|UnixTimeFromSystem|DatetimeStringFromSystem|DatetimeDictFromSystem|DateStringFromSystem|DateDictFromSystem|TimeStringFromSystem|TimeDictFromSystem)' } | ForEach-Object Name | Select-Object -Unique) $clock
    foreach ($name in 'WorkerThreadPool', 'WorkerThreadPoolInstance', 'GodotThread') { & $type "Godot.$name" $threads }
    & $need (& $g 'GodotObject') @('GetInstanceId') 'is another number in every run: use an id of your own'
    & $need (& $g 'SceneTree') @('CreateTimer') 'waits outside the state, so a rollback cannot take it back: count ticks'
    & $maths @(foreach ($name in 'Mathf', 'Vector2', 'Vector3', 'Quaternion', 'Basis', 'Transform2D', 'Transform3D', 'Projection') { & $g $name })
}
$all = @($rows | Select-Object -Unique)
[System.IO.File]::WriteAllText($Out, ($all -join "`n") + "`n")
"$plain .NET rows, $($all.Count - $plain) Godot rows, $($all.Count) in all"
