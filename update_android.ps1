param(
    [string]$SourceRoot = "D:\Documents\extentions\spicychat-qol"
)

$ErrorActionPreference = "Stop"

$TargetRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$TargetExtension = Join-Path $TargetRoot "extension"
$AndroidApp = Join-Path $TargetRoot "android_app"
$AndroidJs = Join-Path $AndroidApp "assets\js"
$AndroidCss = Join-Path $AndroidApp "assets\css"
$AndroidOptions = Join-Path $AndroidApp "assets\options"
$BundleService = Join-Path $AndroidApp "lib\services\js_bundle_service.dart"

function Fail([string]$Message) {
    throw $Message
}

function Read-Utf8Text([string]$Path) {
    return [System.IO.File]::ReadAllText(
        $Path,
        [System.Text.UTF8Encoding]::new($false)
    )
}

function Resolve-ExtensionRoot([string]$RequestedRoot) {
    if (Test-Path -LiteralPath (Join-Path $RequestedRoot "manifest.json")) {
        return (Resolve-Path -LiteralPath $RequestedRoot).Path
    }

    if (-not (Test-Path -LiteralPath $RequestedRoot)) {
        Fail "Extension source folder was not found: $RequestedRoot"
    }

    $Candidates = @(
        Get-ChildItem -LiteralPath $RequestedRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "manifest.json") }
    )

    if ($Candidates.Count -eq 1) {
        return $Candidates[0].FullName
    }

    Fail "Could not find one clear extension root containing manifest.json inside: $RequestedRoot"
}

function Ordered-Unique([object[]]$Items) {
    $Seen = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    $Result = [System.Collections.Generic.List[string]]::new()

    foreach ($Item in $Items) {
        $Text = [string]$Item
        if ($Text -and $Seen.Add($Text)) {
            $Result.Add($Text)
        }
    }

    return @($Result)
}

function Copy-IfChanged {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    if (-not (Test-Path -LiteralPath $Source)) {
        Fail "Required source file was not found: $Source"
    }

    New-Item -ItemType Directory -Path (Split-Path -Parent $Destination) -Force | Out-Null

    $Copy = $true
    if (Test-Path -LiteralPath $Destination) {
        $Copy = (
            (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash -ne
            (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash
        )
    }

    if ($Copy) {
        Copy-Item -LiteralPath $Source -Destination $Destination -Force
        Write-Host "Updated: $Destination" -ForegroundColor Green
        $script:ChangedCount++
    }
}

function Write-IfChanged {
    param(
        [Parameter(Mandatory = $true)][string]$Destination,
        [Parameter(Mandatory = $true)][string]$Content
    )

    New-Item -ItemType Directory -Path (Split-Path -Parent $Destination) -Force | Out-Null

    $Old = $null
    if (Test-Path -LiteralPath $Destination) {
        $Old = Read-Utf8Text $Destination
    }

    if ($Old -cne $Content) {
        [System.IO.File]::WriteAllText(
            $Destination,
            $Content,
            [System.Text.UTF8Encoding]::new($false)
        )
        Write-Host "Updated: $Destination" -ForegroundColor Green
        $script:ChangedCount++
    }
}

function Get-AndroidOptionsHtml([string]$SourceFile) {
    $Html = Read-Utf8Text $SourceFile
    $NewLine = if ($Html.Contains("`r`n")) { "`r`n" } else { "`n" }

    if (-not $Html.Contains('name="viewport"')) {
        $CharsetRegex = [regex]::new(
            '(<meta\s+charset=["''][^"'']+["'']\s*/?>)',
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )

        if (-not $CharsetRegex.IsMatch($Html)) {
            Fail "Could not find the charset tag in options.html."
        }

        $Html = $CharsetRegex.Replace(
            $Html,
            '$1' + $NewLine + '  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">',
            1
        )
    }

    if (-not $Html.Contains('options-bridge.js')) {
        # Android bootstrap must precede the first modular Settings script.
        # Since 0.2.47, many scripts execute BEFORE options.js.
        $ScriptRegex = [regex]::new(
            '<script\b[^>]*\bsrc=["''][^"'']+\.js(?:[?#][^"'']*)?["''][^>]*>\s*</script>',
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
        $FirstScript = $ScriptRegex.Match($Html)
        if (-not $FirstScript.Success) {
            Fail "Could not find a JavaScript script tag in options.html."
        }
        $Html = $Html.Insert(
            $FirstScript.Index,
            '<script src="options-bridge.js"></script>' + $NewLine + '  '
        )
    }

    return $Html
}

function Get-LocalOptionsScriptSources([string]$OptionsHtmlFile) {
    $Html = Read-Utf8Text $OptionsHtmlFile
    $Matches = [regex]::Matches(
        $Html,
        '<script\s+[^>]*src=["''][^"'']+["''][^>]*></script>',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    )

    $Result = [System.Collections.Generic.List[string]]::new()
    $Seen = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )

    foreach ($Match in $Matches) {
        $SourceMatch = [regex]::Match(
            $Match.Value,
            'src=["''](?<src>[^"'']+)["'']',
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
        if (-not $SourceMatch.Success) { continue }

        $Source = $SourceMatch.Groups['src'].Value.Trim()
        if (-not $Source) { continue }

        # Only mirror local extension JavaScript. Remote/data/blob URLs are not
        # part of the Android options asset bundle.
        if ($Source -match '^(?i:https?:|data:|blob:|//)') { continue }

        $Clean = ($Source -split '[?#]', 2)[0]
        if ($Clean -and $Clean -match '(?i)\.js$' -and $Seen.Add($Clean)) {
            $Result.Add($Clean)
        }
    }

    return @($Result)
}

function Get-LocalOptionsStyleSources([string]$OptionsHtmlFile) {
    $Html = Read-Utf8Text $OptionsHtmlFile
    $Matches = [regex]::Matches(
        $Html,
        '<link\b[^>]*\bhref=["''][^"'']+["''][^>]*>',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    )

    $Result = [System.Collections.Generic.List[string]]::new()
    $Seen = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )

    foreach ($Match in $Matches) {
        $HrefMatch = [regex]::Match(
            $Match.Value,
            'href=["''](?<href>[^"'']+)["'']',
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
        if (-not $HrefMatch.Success) { continue }

        $Source = $HrefMatch.Groups['href'].Value.Trim()
        if (-not $Source) { continue }
        if ($Source -match '^(?i:https?:|data:|blob:|//)') { continue }

        $Clean = ($Source -split '[?#]', 2)[0]
        if ($Clean -and $Clean -match '(?i)\.css$' -and $Seen.Add($Clean)) {
            $Result.Add($Clean)
        }
    }

    return @($Result)
}

function Remove-OptionsDependencyReference {
    param(
        [Parameter(Mandatory = $true)][string]$Html,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    $Escaped = [regex]::Escape($RelativePath)

    if ($RelativePath -match '(?i)\.js$') {
        $Pattern = '<script\b[^>]*\bsrc=["'']' + $Escaped + '(?:[?#][^"'']*)?["''][^>]*>\s*</script>'
    }
    elseif ($RelativePath -match '(?i)\.css$') {
        $Pattern = '<link\b[^>]*\bhref=["'']' + $Escaped + '(?:[?#][^"'']*)?["''][^>]*>'
    }
    else {
        return $Html
    }

    return [regex]::Replace(
        $Html,
        $Pattern,
        '',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    )
}

function Get-AndroidOptionsCss {
    param(
        [string]$SourceFile,
        [string]$ExistingAndroidFile
    )

    $DesktopCss = (Read-Utf8Text $SourceFile).TrimEnd()
    $Marker = "/* Android WebView / phone layout */"
    $MobileBlock = $null

    if (Test-Path -LiteralPath $ExistingAndroidFile) {
        $Existing = Read-Utf8Text $ExistingAndroidFile
        $Index = $Existing.IndexOf($Marker)
        if ($Index -ge 0) {
            $MobileBlock = $Existing.Substring($Index).Trim()
        }
    }

    if (-not $MobileBlock) {
        $MobileBlock = @'
/* Android WebView / phone layout */
@media (max-width: 700px) {
  html { -webkit-text-size-adjust: 100%; }

  main {
    width: calc(100vw - 20px);
    padding: 16px 0 calc(90px + env(safe-area-inset-bottom));
  }

  h1 { font-size: 24px; }
  h2 { font-size: 17px; }

  .tabs {
    position: sticky;
    top: 0;
    z-index: 10;
    flex-wrap: nowrap;
    overflow-x: auto;
    overscroll-behavior-x: contain;
    scrollbar-width: none;
    background: rgba(15, 15, 16, 0.97);
    padding: 8px 0 10px;
  }

  .tabs::-webkit-scrollbar { display: none; }
  .tab-button { flex: 0 0 auto; white-space: nowrap; }

  .card {
    border-radius: 11px;
    padding: 13px;
    margin: 11px 0;
  }

  .row { align-items: flex-start; }
  .row input[type="checkbox"] { margin-top: 3px; flex: 0 0 auto; }

  input, select, textarea, button { font-size: 16px; }

  .manager-add-row,
  .bot-manager-list { grid-template-columns: 1fr; }

  footer {
    padding: 10px 0 max(10px, env(safe-area-inset-bottom));
    flex-wrap: wrap;
  }

  #save { min-height: 44px; }
}
'@
    }

    return $DesktopCss + "`r`n`r`n" + $MobileBlock.Trim() + "`r`n"
}

function Update-BundleList {
    param(
        [string]$DartFile,
        [string[]]$ManifestScripts,
        [string[]]$ManifestStyles,
        [string]$ManifestVersion
    )

    if (-not (Test-Path -LiteralPath $DartFile)) {
        Fail "Updater-aware js_bundle_service.dart was not found: $DartFile"
    }

    $Content = Read-Utf8Text $DartFile

    # v0.1.5+ owns a native QoL updater. Never regenerate this whole Dart file:
    # doing that would delete its QolUpdateService constructor, downloaded
    # Options support, and reload hooks. Only update the bundled fallback
    # version and manifest-ordered bundled JS list.
    if (-not ($Content.Contains("JsBundleService({required this.qolUpdates,") -or $Content.Contains("JsBundleService({required this.qolUpdates})"))) {
        Fail "js_bundle_service.dart is not the updater-aware Android loader. Refusing to overwrite it."
    }

    $VersionPattern = "static const bundledExtensionVersion = '[^']*';"
    $VersionRegex = [regex]::new($VersionPattern)
    if (-not $VersionRegex.IsMatch($Content)) {
        Fail "Could not find bundledExtensionVersion in js_bundle_service.dart."
    }

    $Content = $VersionRegex.Replace(
        $Content,
        "static const bundledExtensionVersion = '$ManifestVersion';",
        1
    )

    $Entries = [System.Collections.Generic.List[string]]::new()
    foreach ($ScriptPath in $ManifestScripts) {
        $FileName = [System.IO.Path]::GetFileName(($ScriptPath -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        $Entries.Add("    'assets/js/$FileName',")
    }
    $EntriesText = $Entries -join "`r`n"

    $ListRegex = [regex]::new(
        '(?ms)^  static const _bundledJsFiles = \[\r?\n.*?^  \];'
    )
    if (-not $ListRegex.IsMatch($Content)) {
        Fail "Could not find _bundledJsFiles in js_bundle_service.dart."
    }

    $Replacement = "  static const _bundledJsFiles = [`r`n" +
        $EntriesText +
        "`r`n  ];"

    $Content = $ListRegex.Replace($Content, $Replacement, 1)

    # Generate the APK fallback stylesheet list from the same manifest as JS.
    # Otherwise a new CSS module would be copied into assets but never loaded.
    $CssEntries = [System.Collections.Generic.List[string]]::new()
    foreach ($CssPath in $ManifestStyles) {
        $FileName = [System.IO.Path]::GetFileName(($CssPath -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        $CssEntries.Add("    'assets/css/$FileName',")
    }
    $CssEntriesText = $CssEntries -join "`r`n"
    $CssListRegex = [regex]::new(
        '(?ms)^  static const _bundledCssFiles = \[\r?\n.*?^  \];'
    )
    if (-not $CssListRegex.IsMatch($Content)) {
        Fail "Could not find _bundledCssFiles list in js_bundle_service.dart."
    }
    $CssReplacement = "  static const _bundledCssFiles = [`r`n" +
        $CssEntriesText +
        "`r`n  ];"
    $Content = $CssListRegex.Replace($Content, $CssReplacement, 1)

    Write-IfChanged -Destination $DartFile -Content $Content
}

$script:ChangedCount = 0
$ResolvedSource = Resolve-ExtensionRoot $SourceRoot

if (-not (Test-Path -LiteralPath $AndroidApp)) {
    Fail "Android project was not found: $AndroidApp"
}

$ManifestPath = Join-Path $ResolvedSource "manifest.json"
$Manifest = Read-Utf8Text $ManifestPath | ConvertFrom-Json

$ContentJsRaw = [System.Collections.Generic.List[string]]::new()
$ContentCssRaw = [System.Collections.Generic.List[string]]::new()
$WebResourcesRaw = [System.Collections.Generic.List[string]]::new()

foreach ($Group in @($Manifest.content_scripts)) {
    foreach ($Item in @($Group.js)) {
        if ($Item) { $ContentJsRaw.Add([string]$Item) }
    }

    foreach ($Item in @($Group.css)) {
        if ($Item) { $ContentCssRaw.Add([string]$Item) }
    }
}

foreach ($Group in @($Manifest.web_accessible_resources)) {
    foreach ($Item in @($Group.resources)) {
        if ($Item) { $WebResourcesRaw.Add([string]$Item) }
    }
}

$ContentScripts = Ordered-Unique $ContentJsRaw
$ContentStyles = Ordered-Unique $ContentCssRaw
$WebResources = Ordered-Unique $WebResourcesRaw
$WebResourceJs = @($WebResources | Where-Object { $_ -match '\.js$' })

if ($ContentScripts.Count -eq 0) {
    Fail "manifest.json contains no content JavaScript."
}

# DS_ANDROID_CI_LAZY_LOADER_CONTRACT: verify the upstream loader *before*
# mirroring any assets, so an incompatible release never silently packages.
if ($ContentScripts -contains 'content/on-demand-modules.js') {
    $LoaderSource = Read-Utf8Text (Join-Path $ResolvedSource 'content\on-demand-modules.js')
    $BundleSource = Read-Utf8Text $BundleService
    $WebViewSource = Read-Utf8Text (Join-Path $AndroidApp 'lib\screens\webview_screen.dart')
    $ImportAnchor = '    const promise = import(chrome.runtime.getURL(path)).then(() => {'
    # The revised native adapter accepts only this exact reviewed new loader.
    $LoaderBytes = [System.Text.Encoding]::UTF8.GetBytes($LoaderSource.Replace("`r`n", "`n"))
    $LoaderHeader = [System.Text.Encoding]::UTF8.GetBytes("blob $($LoaderBytes.Length)`0")
    $LoaderSha = [System.Security.Cryptography.SHA1]::Create()
    try {
        $LoaderBlob = [System.BitConverter]::ToString($LoaderSha.ComputeHash([byte[]]($LoaderHeader + $LoaderBytes))).Replace('-', '').ToLowerInvariant()
    } finally { $LoaderSha.Dispose() }
    $ReviewedLoader = $LoaderBlob -in @('48fce41aaa6ca788b9ae2f0369aeb5205c4a9b97', '9c83bb40a0be908cb2b4ef7094a5ff242b8e2ee8', '718280260ca099b7d08d5511013e02968c565bf3', '7d7e76a8cf321e1217b8ead56eafb5babde33c6e', '904f0138aad4285b05133553156d5d88edb9ac0f','752aa63f8caa139f10dc58bfda71c0a1fcdd5721','42e7c6349117622b093499eed787f1c49f11d109', 'f9e7f80cd7594023c58de33476f4a7cac82ca1db', 'fd08be7078c88ac6d977354b5aba313a25a408d1') -and
        $LoaderSource.Contains('      return import(chrome.runtime.getURL(path)).then(() => true);') -and
        $BundleSource.Contains($LoaderBlob)
    if ((-not $LoaderSource.Contains($ImportAnchor) -and -not $ReviewedLoader) -or
        -not $BundleSource.Contains("const importAnchor = '$ImportAnchor';") -or
        -not $BundleSource.Contains("file.endsWith('/on-demand-modules.js')") -or
        -not $BundleSource.Contains('dsLoadOptionalQolModule') -or
        -not $WebViewSource.Contains("handlerName: 'dsLoadOptionalQolModule'")) {
        Fail 'QoL on-demand loader changed or Android bridge is absent. Update Android before building.'
    }

    $ModulesBlock = [regex]::Match($LoaderSource,
        '(?s)const MODULES\s*=\s*Object\.freeze\(\{(?<items>.*?)\}\);')
    # DS_ANDROID_V145_SYNC_POLICY_PARITY: Android runtime + updater must agree.
    $UpdaterSource = Read-Utf8Text (Join-Path $AndroidApp 'lib\services\qol_update_service.dart')
    $AllowedBlock = [regex]::Match($UpdaterSource,
        '(?s)static const Set<String> androidSupportedOptionalModules\s*=\s*<String>\s*\{(?<items>.*?)\};')
    $DesktopBlock = [regex]::Match($UpdaterSource,
        '(?s)static const Set<String> androidUnavailableOptionalModules\s*=\s*<String>\s*\{(?<items>.*?)\};')
    if (-not $ModulesBlock.Success -or -not $AllowedBlock.Success -or -not $DesktopBlock.Success) {
        Fail 'Cannot audit QoL optional-module map against Android runtime policy.'
    }
    if (-not $BundleSource.Contains('QolUpdateService.optionalModuleRejectionReason(relative, source)') -or
        -not $BundleSource.Contains('qolUpdates.isVerifiedOptionalModulePath(relative)') -or
        -not $UpdaterSource.Contains('DS_ANDROID_FLEXIBLE_OPTIONAL_V1')) {
        Fail 'Android optional-module runtime capability policy is missing.'
    }
    $Modules = [regex]::Matches($ModulesBlock.Groups['items'].Value,
        '"[^"]+"\s*:\s*"(?<relative>content/[^"]+\.js)"')
    $UpdaterAllowed = @([regex]::Matches($AllowedBlock.Groups['items'].Value,
        "'(?<relative>content/[^']+\.js)'") | ForEach-Object {
            $_.Groups['relative'].Value
        })
    $DesktopExcluded = @([regex]::Matches($DesktopBlock.Groups['items'].Value,
        "'(?<relative>content/[^']+\.js)'") | ForEach-Object {
            $_.Groups['relative'].Value
        })
    # DS_ANDROID_V145_287_ARCHIVE_PRESET_GUARD: reject a release that contains
    # the new Archive preset module without the Android-native catalog bridge.
    if ($WebResources -contains 'content/archive-blocking-presets.js' -and
        (-not $UpdaterSource.Contains('fetchAndroidArchivePresetCatalog') -or
         -not $WebViewSource.Contains("type == 'DS_ARCHIVE_BLOCK_PRESET_CATALOG'") -or
         -not (Read-Utf8Text (Join-Path $AndroidJs 'bridge.js')).Contains('DS_ANDROID_V145_287_RUNTIME_PROMISE'))) {
        Fail 'Archive Blocking Presets needs its native Android catalog and Promise bridge.'
    }
    if ($Modules.Count -eq 0) {
        Fail 'QoL on-demand loader has no recognizable module declarations.'
    }
    foreach ($Entry in $Modules) {
        $RelativeModule = $Entry.Groups['relative'].Value
        if ($WebResources -notcontains $RelativeModule) {
            Fail "QoL optional module not declared as web-accessible: $RelativeModule"
        }
        if ($DesktopExcluded -contains $RelativeModule) {
            # Archive Community Themes uses desktop background messaging;
            # Bulk Research Export relies on real helper/browser tabs.
            if ($RelativeModule -eq 'content/bulk-chat-research.js' -and
                -not $BundleSource.Contains("file.endsWith('/bulk-chat-research.js')")) {
                Fail 'Android desktop-only Research Export guard is missing.'
            }
            if ($RelativeModule -eq 'content/archive-community-themes.js' -and
                -not $BundleSource.Contains('archive-community-themes')) {
                Fail 'Android Archive Community Themes exclusion is missing.'
            }
            continue
        }
        # DS_ANDROID_FLEXIBLE_OPTIONAL_V1: New declared modules are screened
        # against native APIs after verified download, not blocked at build time.
        if ($UpdaterAllowed -notcontains $RelativeModule) {
            Write-Host "New optional QoL module: $RelativeModule (runtime capability-screened)" -ForegroundColor Yellow
        }
    }
    Write-Host "Android lazy-module compatibility verified ($($Modules.Count) upstream modules)." -ForegroundColor Green
}

Write-Host ""
Write-Host "FULL Android sync: SpicyChat QOL extension -> Android app" -ForegroundColor Cyan
Write-Host "From: $ResolvedSource"
Write-Host "To:   $TargetRoot"
Write-Host ""

# 1) Mirror the complete current extension source for the Android repository.
New-Item -ItemType Directory -Path $TargetExtension -Force | Out-Null

$RoboArgs = @(
    $ResolvedSource,
    $TargetExtension,
    "/MIR",
    "/FFT",
    "/R:2",
    "/W:1",
    "/NFL",
    "/NDL",
    "/NJH",
    "/NJS",
    "/NP",
    "/XD",
    ".git",
    ".github",
    "node_modules",
    "build",
    "dist",
    "/XF",
    "*.zip",
    "*.apk",
    "*.crx"
)

if ($IsLinux) {
    & rsync -a --delete --exclude=.git --exclude=.github --exclude=node_modules --exclude=build --exclude=dist '--exclude=*.zip' '--exclude=*.apk' '--exclude=*.crx' ($ResolvedSource + '/') ($TargetExtension + '/') | Out-Null
    $RoboCopyExitCode = if ($LASTEXITCODE -eq 0) { 0 } else { 8 }
} else {
    & robocopy @RoboArgs | Out-Null
    $RoboCopyExitCode = $LASTEXITCODE
}

if ($RoboCopyExitCode -ge 8) {
    Fail "Could not mirror the extension folder. Robocopy exit code: $RoboCopyExitCode"
}

# Robocopy uses non-zero success codes (for example 1 means files were copied).
# GitHub Actions' PowerShell wrapper propagates the final native-process
# LASTEXITCODE, so a successful sync could otherwise be reported as exit code 1.
$global:LASTEXITCODE = 0

# 2) Copy every JS content script from every manifest content_scripts block.
New-Item -ItemType Directory -Path $AndroidJs -Force | Out-Null

$AllowedJs = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)
[void]$AllowedJs.Add("bridge.js")
[void]$AllowedJs.Add("android-message-longpress.js")

$SeenFileNames = @{}

foreach ($RelativePath in $ContentScripts) {
    $SourceFile = Join-Path $ResolvedSource ($RelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    $FileName = [System.IO.Path]::GetFileName($SourceFile)

    if ($SeenFileNames.ContainsKey($FileName) -and $SeenFileNames[$FileName] -ne $RelativePath) {
        Fail "Two extension scripts use the same filename '$FileName'. Android's flat JS asset folder cannot safely represent both."
    }
    $SeenFileNames[$FileName] = $RelativePath
    [void]$AllowedJs.Add($FileName)

    $Destination = Join-Path $AndroidJs $FileName

    # Keep shared content scripts byte-for-byte current. Chat export routes
    # downloads through the shared DS.downloadTextFile() path; Android's
    # bridge handles the generated/native download side.
    Copy-IfChanged -Source $SourceFile -Destination $Destination
}

# 3) Copy current JS web_accessible_resources too.
# These are not automatically injected; they are kept available for loader scripts.
foreach ($RelativePath in $WebResourceJs) {
    $SourceFile = Join-Path $ResolvedSource ($RelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    $FileName = [System.IO.Path]::GetFileName($SourceFile)

    if ($SeenFileNames.ContainsKey($FileName) -and $SeenFileNames[$FileName] -ne $RelativePath) {
        Fail "A web-accessible script conflicts with another Android JS filename: $FileName"
    }

    $SeenFileNames[$FileName] = $RelativePath
    [void]$AllowedJs.Add($FileName)

    Copy-IfChanged -Source $SourceFile -Destination (Join-Path $AndroidJs $FileName)
}

# Remove JS assets that were removed from the current extension, preserving Android bridge.js.
Get-ChildItem -LiteralPath $AndroidJs -Filter "*.js" -File | ForEach-Object {
    if (-not $AllowedJs.Contains($_.Name)) {
        Remove-Item -LiteralPath $_.FullName -Force
        Write-Host "Removed stale Android JS: $($_.Name)" -ForegroundColor Yellow
        $script:ChangedCount++
    }
}

$AndroidLongPress = Join-Path $AndroidJs "android-message-longpress.js"
if (-not (Test-Path -LiteralPath $AndroidLongPress)) {
    Fail "Android-only message long-press asset is missing: $AndroidLongPress"
}

# 4) Copy every CSS file declared by content_scripts.
New-Item -ItemType Directory -Path $AndroidCss -Force | Out-Null

$AllowedCss = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)

foreach ($RelativePath in $ContentStyles) {
    $SourceFile = Join-Path $ResolvedSource ($RelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    $FileName = [System.IO.Path]::GetFileName($SourceFile)
    [void]$AllowedCss.Add($FileName)

    Copy-IfChanged -Source $SourceFile -Destination (Join-Path $AndroidCss $FileName)
}

Get-ChildItem -LiteralPath $AndroidCss -Filter "*.css" -File | ForEach-Object {
    if (-not $AllowedCss.Contains($_.Name)) {
        Remove-Item -LiteralPath $_.FullName -Force
        Write-Host "Removed stale Android CSS: $($_.Name)" -ForegroundColor Yellow
        $script:ChangedCount++
    }
}

# DS_ANDROID_V057_BINARY_RESOURCE_FIX: package the optional published Archive cover for the
# embedded fallback, too. The runtime updater separately downloads/validates
# the raw PNG when remote QoL assets are active.
$ArchiveCoverSource = Join-Path $ResolvedSource "icons\qol-archive-cover.png"
if (Test-Path -LiteralPath $ArchiveCoverSource) {
    New-Item -ItemType Directory -Path $AndroidOptions -Force | Out-Null
    Copy-IfChanged -Source $ArchiveCoverSource -Destination (
        Join-Path $AndroidOptions "qol-archive-cover.png"
    )
}

# 5) Sync the extension Options UI while retaining Android bridge/mobile additions.
$OptionsPage = if ($Manifest.options_page) {
    [string]$Manifest.options_page
}
elseif ($Manifest.options_ui -and $Manifest.options_ui.page) {
    [string]$Manifest.options_ui.page
}
else {
    $null
}

if ($OptionsPage) {
    New-Item -ItemType Directory -Path $AndroidOptions -Force | Out-Null

    $SourceOptionsHtml = Join-Path $ResolvedSource ($OptionsPage -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $SourceOptionsHtml)) {
        Fail "Extension options page was not found: $OptionsPage"
    }

    $OptionsScriptSources = Get-LocalOptionsScriptSources $SourceOptionsHtml
    $OptionsStyleSources = Get-LocalOptionsStyleSources $SourceOptionsHtml

    # Core files are required. Extra split files are mirrored when present.
    # If the extension accidentally leaves a stale optional <script>/<link>
    # reference behind, Android removes only that dead tag and continues.
    $RequiredOptionScripts = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    [void]$RequiredOptionScripts.Add("options.js")
    [void]$RequiredOptionScripts.Add("feature-registry.js")

    # v0.2.92: Creator Backups uses a runtime script tag instead of an HTML tag.
    # Keep the deferred source in the APK's bundled fallback. This does not
    # modify upstream QoL and it is still checked like every other dependency.
    $CreatorLazySource = Join-Path $ResolvedSource 'settings\options-lazy-tab-cleanup.js'
    if ($OptionsScriptSources -notcontains 'settings/features/options-creator-backups.js' -and
        (Test-Path -LiteralPath $CreatorLazySource) -and
        (Read-Utf8Text $CreatorLazySource).Contains('ensureCreatorBackupModuleLoaded')) {
        $OptionsScriptSources = Ordered-Unique @(
            @($OptionsScriptSources) + @('settings/features/options-creator-backups.js')
        )
        [void]$RequiredOptionScripts.Add('options-creator-backups.js')
    }

    $RequiredOptionStyles = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    [void]$RequiredOptionStyles.Add("options.css")

    $MissingOptionalDependencies = [System.Collections.Generic.List[string]]::new()

    foreach ($RelativeScript in $OptionsScriptSources) {
        $NormalizedScript = $RelativeScript -replace '/', [System.IO.Path]::DirectorySeparatorChar
        $SourceFile = Join-Path (Split-Path -Parent $SourceOptionsHtml) $NormalizedScript
        $FileName = [System.IO.Path]::GetFileName($NormalizedScript)

        if (-not (Test-Path -LiteralPath $SourceFile)) {
            if ($RequiredOptionScripts.Contains($FileName)) {
                Fail "Required Options script does not exist: $RelativeScript"
            }

            Write-Host "Ignoring stale optional Options script reference: $RelativeScript" -ForegroundColor Yellow
            $MissingOptionalDependencies.Add($RelativeScript)
            continue
        }

        Copy-IfChanged `
            -Source $SourceFile `
            -Destination (Join-Path $AndroidOptions $FileName)
    }

    foreach ($RelativeStyle in $OptionsStyleSources) {
        $NormalizedStyle = $RelativeStyle -replace '/', [System.IO.Path]::DirectorySeparatorChar
        $SourceFile = Join-Path (Split-Path -Parent $SourceOptionsHtml) $NormalizedStyle
        $FileName = [System.IO.Path]::GetFileName($NormalizedStyle)

        if (-not (Test-Path -LiteralPath $SourceFile)) {
            if ($RequiredOptionStyles.Contains($FileName)) {
                Fail "Required Options stylesheet does not exist: $RelativeStyle"
            }

            Write-Host "Ignoring stale optional Options stylesheet reference: $RelativeStyle" -ForegroundColor Yellow
            $MissingOptionalDependencies.Add($RelativeStyle)
            continue
        }

        $Destination = Join-Path $AndroidOptions $FileName

        if ($FileName -ieq "options.css") {
            Write-IfChanged `
                -Destination $Destination `
                -Content (Get-AndroidOptionsCss -SourceFile $SourceFile -ExistingAndroidFile $Destination)
        }
        else {
            Copy-IfChanged -Source $SourceFile -Destination $Destination
        }
    }

    $AndroidOptionsHtml = Get-AndroidOptionsHtml $SourceOptionsHtml
    foreach ($MissingDependency in $MissingOptionalDependencies) {
        $AndroidOptionsHtml = Remove-OptionsDependencyReference `
            -Html $AndroidOptionsHtml `
            -RelativePath $MissingDependency
    }

    Write-IfChanged `
        -Destination (Join-Path $AndroidOptions "options.html") `
        -Content $AndroidOptionsHtml

    # The Android release history belongs to this repository, not the extension.
    Copy-IfChanged -Source (Join-Path $TargetRoot "android-CHANGELOG.md") `
        -Destination (Join-Path $AndroidOptions "android-CHANGELOG.md")

    # Text resources read by the Options UI through the Android native bridge.
    foreach ($Name in @("CHANGELOG.md", "CHANGELOG-LEGACY.md", "features.md")) {
        $SourceFile = Join-Path $ResolvedSource $Name
        if (Test-Path -LiteralPath $SourceFile) {
            Copy-IfChanged `
                -Source $SourceFile `
                -Destination (Join-Path $AndroidOptions $Name)
        }
    }

    if (-not (Test-Path -LiteralPath (Join-Path $AndroidOptions "options-bridge.js"))) {
        Fail "Android-only options-bridge.js is missing."
    }

    # Verify every dependency that survived sanitization.
    foreach ($RelativeScript in $OptionsScriptSources) {
        if ($MissingOptionalDependencies.Contains($RelativeScript)) { continue }

        $FileName = [System.IO.Path]::GetFileName(
            ($RelativeScript -replace '/', [System.IO.Path]::DirectorySeparatorChar)
        )
        if (-not (Test-Path -LiteralPath (Join-Path $AndroidOptions $FileName))) {
            Fail "Verification failed: Android Options is missing $RelativeScript"
        }
    }

    foreach ($RelativeStyle in $OptionsStyleSources) {
        if ($MissingOptionalDependencies.Contains($RelativeStyle)) { continue }

        $FileName = [System.IO.Path]::GetFileName(
            ($RelativeStyle -replace '/', [System.IO.Path]::DirectorySeparatorChar)
        )
        if (-not (Test-Path -LiteralPath (Join-Path $AndroidOptions $FileName))) {
            Fail "Verification failed: Android Options is missing $RelativeStyle"
        }
    }

    if ($OptionsScriptSources -contains "feature-registry.js") {
        $RegistryFile = Join-Path $AndroidOptions "feature-registry.js"
        $RegistryText = Read-Utf8Text $RegistryFile
        if (-not $RegistryText.Contains("SpicyChatQoLFeatureRegistry")) {
            Fail "Verification failed: feature-registry.js does not define SpicyChatQoLFeatureRegistry."
        }
    }
}

# 6) Register every current content script for Android injection in manifest order.
$PublicQolVersion = if ($Manifest.version_name) { [string]$Manifest.version_name } else { [string]$Manifest.version }
if ($PublicQolVersion -notmatch '^[0-9]+\.[0-9]+\.[0-9]+$' -or [version]$PublicQolVersion -ne [version]([string]$Manifest.version)) {
    Fail "Invalid public QoL version: $PublicQolVersion"
}
Update-BundleList -DartFile $BundleService -ManifestScripts $ContentScripts -ManifestStyles $ContentStyles -ManifestVersion $PublicQolVersion

# Guard against the old PowerShell encoding-corruption failure mode.
$BundleSize = (Get-Item -LiteralPath $BundleService).Length
if ($BundleSize -gt 262144) {
    Fail "js_bundle_service.dart is unexpectedly large ($BundleSize bytes). Refusing to build a likely corrupted Android app."
}

# 7) Verify the complete current manifest set before allowing a build.
foreach ($RelativePath in $ContentScripts) {
    $SourceFile = Join-Path $ResolvedSource ($RelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    $FileName = [System.IO.Path]::GetFileName($SourceFile)
    $Destination = Join-Path $AndroidJs $FileName

    if (-not (Test-Path -LiteralPath $Destination)) {
        Fail "Verification failed: Android is missing $RelativePath"
    }

    if (
        (Get-FileHash -LiteralPath $SourceFile -Algorithm SHA256).Hash -ne
        (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash
    ) {
        Fail "Verification failed: Android copy differs from extension source: $RelativePath"
    }
}

foreach ($RelativePath in $WebResourceJs) {
    $SourceFile = Join-Path $ResolvedSource ($RelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    $FileName = [System.IO.Path]::GetFileName($SourceFile)
    $Destination = Join-Path $AndroidJs $FileName

    if (-not (Test-Path -LiteralPath $Destination)) {
        Fail "Verification failed: Android is missing web-accessible resource $RelativePath"
    }
}

foreach ($RelativePath in $ContentStyles) {
    $SourceFile = Join-Path $ResolvedSource ($RelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    $FileName = [System.IO.Path]::GetFileName($SourceFile)
    $Destination = Join-Path $AndroidCss $FileName

    if (
        -not (Test-Path -LiteralPath $Destination) -or
        (Get-FileHash -LiteralPath $SourceFile -Algorithm SHA256).Hash -ne
        (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash
    ) {
        Fail "Verification failed: Android CSS is missing/outdated: $RelativePath"
    }
}

$BundleText = Read-Utf8Text $BundleService

if (-not $BundleText.Contains("String get extensionVersion")) {
    Fail "Verification failed: js_bundle_service.dart lost the Android extensionVersion bridge."
}
if (-not $BundleText.Contains("__spicyChatQolBundledVersion")) {
    Fail "Verification failed: js_bundle_service.dart lost the JavaScript extension-version bridge."
}
if (-not ($BundleText.Contains("JsBundleService({required this.qolUpdates,") -or $BundleText.Contains("JsBundleService({required this.qolUpdates})"))) {
    Fail "Verification failed: js_bundle_service.dart lost the QoL updater constructor."
}
if (-not $BundleText.Contains("Future<void> reloadAfterQolUpdate()")) {
    Fail "Verification failed: js_bundle_service.dart lost downloaded-bundle reload support."
}

foreach ($RelativePath in $ContentScripts) {
    $FileName = [System.IO.Path]::GetFileName(($RelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar))
    if (-not $BundleText.Contains("assets/js/$FileName")) {
        Fail "Verification failed: $FileName is not registered in js_bundle_service.dart."
    }
}

Write-Host ""
Write-Host "FULL Android sync verified." -ForegroundColor Green
Write-Host "Extension version: $($Manifest.version)"
Write-Host "Content JavaScript: $($ContentScripts.Count)/$($ContentScripts.Count)"
Write-Host "Web-accessible JS: $($WebResourceJs.Count)/$($WebResourceJs.Count)"
Write-Host "Content CSS: $($ContentStyles.Count)/$($ContentStyles.Count)"
Write-Host "Changed Android files: $script:ChangedCount"
