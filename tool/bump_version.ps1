param(
    [ValidateSet("patch", "minor", "major")]
    [string]$Part = "patch",
    [string]$PubspecPath = "flutter_app/pubspec.yaml"
)

if (-not (Test-Path -LiteralPath $PubspecPath)) {
    throw "pubspec not found: $PubspecPath"
}

$raw = Get-Content -LiteralPath $PubspecPath -Raw
$match = [regex]::Match($raw, '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)(?:\+\d+)?\s*$')
if (-not $match.Success) {
    throw "version field not found in $PubspecPath"
}

$major = [int]$match.Groups[1].Value
$minor = [int]$match.Groups[2].Value
$patch = [int]$match.Groups[3].Value
switch ($Part) {
    "major" {
        $major += 1
        $minor = 0
        $patch = 0
    }
    "minor" {
        $minor += 1
        $patch = 0
    }
    default {
        if ($patch -ge 9) {
            $minor += 1
            $patch = 0
        } else {
            $patch += 1
        }
    }
}

$next = "$major.$minor.$patch"
$updated = [regex]::Replace($raw, '(?m)^version:\s*.*$', "version: $next", 1)
# Actions resolves run-name before checkout, so keep its version literal in sync.
$pubspecFull = [IO.Path]::GetFullPath($PubspecPath)
$appDir = Split-Path -Parent $pubspecFull
$workflowName = switch (Split-Path -Leaf $appDir) {
    'windows_app' { 'flutter-windows-build.yml' }
    'flutter_app' { 'flutter-android-build.yml' }
}
$workflowPath = $null
if ($workflowName -and (Split-Path -Leaf $pubspecFull) -eq 'pubspec.yaml') {
    $workflowPath = Join-Path (Split-Path -Parent $appDir) ".github/workflows/$workflowName"
}
if ($workflowPath -and (Test-Path -LiteralPath $workflowPath)) {
    $workflow = [IO.File]::ReadAllText($workflowPath)
    $titleVersion = [regex]'(?m)(^run-name: ''[^\r\n]+ V)\d+\.\d+\.\d+(?= )'
    if ($titleVersion.Matches($workflow).Count -ne 1) {
        throw "Expected one versioned run-name in $workflowPath"
    }
    $renamed = $titleVersion.Replace($workflow, [System.Text.RegularExpressions.MatchEvaluator]{
        param($m)
        $m.Groups[1].Value + $next
    })
    [IO.File]::WriteAllText($workflowPath, $renamed, [Text.UTF8Encoding]::new($false))
}

[System.IO.File]::WriteAllText(
    [System.IO.Path]::GetFullPath($PubspecPath),
    $updated.TrimEnd() + [Environment]::NewLine,
    [System.Text.UTF8Encoding]::new($false))

Write-Output "Version bumped: $($match.Groups[0].Value.Trim()) -> version: $next"
