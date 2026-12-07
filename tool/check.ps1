param(
  [switch]$SkipPub,
  [switch]$EnforceLockfile
)
# 本地格式与静态分析入口。测试已整体移除，本脚本不再包含任何测试阶段，
# 也不再调用 tool 下已删除的自检脚本。
$ErrorActionPreference = 'Stop'
$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$flutterRevision = (Get-Content -LiteralPath (Join-Path $repoRoot '.flutter-version') -Raw).Trim()
$packages = @('bili_api', 'bili_player', 'bili_danmaku', 'bili_mux')

function Invoke-Check([string]$Executable, [string[]]$Parameters) {
  & $Executable @Parameters
  if ($LASTEXITCODE -ne 0) {
    throw "$Executable $($Parameters -join ' ') failed: $LASTEXITCODE"
  }
}

function Invoke-PubCheck([string]$Executable, [string[]]$Parameters) {
  if ($EnforceLockfile) {
    $lockHash = (Get-FileHash -LiteralPath 'pubspec.lock' -Algorithm SHA256).Hash
  }
  Invoke-Check $Executable $Parameters
  if ($EnforceLockfile) {
    # Strict resolution accepts noncanonical YAML without rewriting it.
    Invoke-Check $Executable @('pub', 'get')
    if ((Get-FileHash -LiteralPath 'pubspec.lock' -Algorithm SHA256).Hash -ne $lockHash) {
      throw "pub get changed pubspec.lock. Regenerate it with Flutter $flutterRevision and commit the generated lockfile."
    }
  }
}

Push-Location $repoRoot
try {
  Invoke-Check flutter @('--version')
  $sdk = (& flutter --version --machine | ConvertFrom-Json)
  if ($sdk.channel -cne 'stable' -or $sdk.frameworkRevision -cne $flutterRevision) {
    throw "This checkout requires Flutter stable at $flutterRevision. Found $($sdk.channel) at $($sdk.frameworkRevision)."
  }

  if (!$SkipPub) {
    $pubArgs = @('pub', 'get')
    if ($EnforceLockfile) { $pubArgs += '--enforce-lockfile' }
    Invoke-PubCheck flutter $pubArgs
    foreach ($package in $packages) {
      Push-Location (Join-Path $repoRoot "packages/$package")
      try {
        $runner = if ($package -eq 'bili_api') { 'dart' } else { 'flutter' }
        Invoke-PubCheck $runner $pubArgs
      } finally { Pop-Location }
    }
  }

  Invoke-Check dart @('format', '--output=none', '--set-exit-if-changed', 'lib', 'third_party/smooth_scroll_multiplatform/lib', 'third_party/flutter_markdown_plus/lib')
  foreach ($package in $packages) {
    Push-Location (Join-Path $repoRoot "packages/$package")
    try {
      Invoke-Check dart @('format', '--output=none', '--set-exit-if-changed', 'lib')
    } finally { Pop-Location }
  }

  # Manual tool/validation drivers depend on removed dev dependencies, so the
  # analyzer scope stays on the app and package libraries.
  $analyzeTargets = @('lib') + @($packages | ForEach-Object { "packages/$_/lib" })
  Invoke-Check flutter (@('analyze', '--no-pub') + $analyzeTargets)
} finally { Pop-Location }
