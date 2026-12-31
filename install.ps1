# Latex-Copilot installer for Windows 10 (1809 or later) and Windows 11.
#
#   irm https://raw.githubusercontent.com/Vitex-Lucens/LaTeX_Copilot/main/install.ps1 | iex
#   double-click install.cmd    in a copy of the repository (git clone or zip)
#   install.cmd -Uninstall      remove the app (Python, TeX, Ghostscript and Claude Code stay installed)
#
# It asks which AI you'll use and, if there's no TeX, which TeX you'd like, then installs whatever is missing,
# asking before each step: Python (winget, or python.org's installer), TeX (Tectonic, small and without admin
# rights, or MiKTeX and Strawberry Perl, which latexmk needs, with winget), Ghostscript with its official
# installer, and for Claude, Claude Code with Anthropic's. Downloads are checked before they run: Tectonic
# against its published SHA-256, the Python and Ghostscript installers against their makers' signatures.
# Then it installs the app into %LOCALAPPDATA%\latex-copilot, with a `latex-copilot` command and Start-menu and
# desktop icons, and offers to start it. Run it again at any time to update. The app itself needs no admin rights.
#
# Settings (environment variables; -Yes, -SkipPrereqs and -Uninstall also work after install.cmd):
#   LATEX_COPILOT_YES=1            answer yes to every question (and take the suggested choices)
#   LATEX_COPILOT_AI=claude|other  the AI: Claude (installs Claude Code) or another (connected in the app)
#   LATEX_COPILOT_TEX=quick|full|none   the TeX to install: Tectonic, MiKTeX, or none
#   LATEX_COPILOT_SKIP_PREREQS=1   install only the app
#   LATEX_COPILOT_NO_CLAUDE=1      don't offer to install Claude Code (the same as LATEX_COPILOT_AI=other)
#   LATEX_COPILOT_REF=<branch|tag> the version to download (default: main)
#   LATEX_COPILOT_SOURCE=<folder or .zip URL>   install from there instead of GitHub
#
# Written for Windows PowerShell 5.1 (built into Windows), ASCII only, and without `exit`, which would
# close the window when this runs through `irm | iex`.

& {
    $ErrorActionPreference = "Stop"
    $ProgressPreference = "SilentlyContinue"     # Invoke-WebRequest is very slow with its progress bar
    # GitHub needs TLS 1.2, which older Windows PowerShell doesn't always switch on by itself.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $Repo = "Vitex-Lucens/LaTeX_Copilot"
    $Ref = if ($env:LATEX_COPILOT_REF) { $env:LATEX_COPILOT_REF } else { "main" }
    $Prefix = Join-Path $env:LOCALAPPDATA "latex-copilot"
    $AppDir = Join-Path $Prefix "app"
    $BinDir = Join-Path $Prefix "bin"
    $Launcher = Join-Path $BinDir "latex-copilot.cmd"
    $ClaudeBin = Join-Path $env:USERPROFILE ".local\bin"
    $Uninstall = ($args -contains "-Uninstall") -or ($env:LATEX_COPILOT_UNINSTALL -eq "1")
    $AssumeYes = ($args -contains "-Yes") -or ($env:LATEX_COPILOT_YES -eq "1")
    $SkipPrereqs = ($args -contains "-SkipPrereqs") -or ($env:LATEX_COPILOT_SKIP_PREREQS -eq "1")

    function Say([string]$text) { Write-Host "  $text" }
    function Bold([string]$text) { Write-Host $text -ForegroundColor Cyan }
    function Warn([string]$text) { Write-Host $text -ForegroundColor Yellow }
    function Has([string]$name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }

    function Ask([string]$question) {
        if ($AssumeYes) { return $true }
        try { $answer = Read-Host "$question [Y/n]" } catch { return $false }
        return -not ($answer -match '^\s*[nN]')
    }

    # A numbered question: returns the number picked (the default with -Yes, 0 if nobody can answer).
    function Choose([string]$question, [string[]]$options, [int]$default) {
        if ($AssumeYes) { return $default }
        Write-Host ""
        Bold $question
        for ($i = 0; $i -lt $options.Count; $i++) { Write-Host ("  {0}  {1}" -f ($i + 1), $options[$i]) }
        while ($true) {
            try { $answer = Read-Host "Type a number and press Enter [$default]" } catch { return 0 }
            $answer = "$answer".Trim()
            if (-not $answer) { return $default }
            $n = 0
            if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $options.Count) { return $n }
        }
    }

    # Run a program and return its exit code and output. Windows PowerShell 5.1 turns anything a program
    # writes to stderr into an error, so that mustn't stop the script here.
    function Run-Quiet([string]$exe, [string[]]$arguments) {
        $saved = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            $out = & $exe @arguments 2>&1 | ForEach-Object { "$_" }
            return @($LASTEXITCODE, ($out -join "`n"))
        } catch {
            return @(-1, "$_")
        } finally {
            $ErrorActionPreference = $saved
        }
    }

    # Programs installed a moment ago are only on the PATH of new terminals: reload it from the registry.
    function Refresh-Path {
        $parts = @([Environment]::GetEnvironmentVariable("Path", "Machine"),
                   [Environment]::GetEnvironmentVariable("Path", "User"), $ClaudeBin, $BinDir) | Where-Object { $_ }
        $env:Path = ($parts -join ";")
    }

    function Add-UserPath([string]$dir) {
        $user = [Environment]::GetEnvironmentVariable("Path", "User")
        if (-not $user) { $user = "" }
        $entries = @($user -split ";" | Where-Object { $_ })
        if ($entries -notcontains $dir) {
            [Environment]::SetEnvironmentVariable("Path", (($entries + @($dir)) -join ";"), "User")
        }
        if (($env:Path -split ";") -notcontains $dir) { $env:Path = "$env:Path;$dir" }
    }

    function Remove-UserPath([string]$dir) {
        $user = [Environment]::GetEnvironmentVariable("Path", "User")
        if (-not $user) { return }
        $entries = @($user -split ";" | Where-Object { $_ -and ($_ -ne $dir) })
        [Environment]::SetEnvironmentVariable("Path", ($entries -join ";"), "User")
    }

    # Python 3.10 or newer: returns @{ Exe = full path; Launch = how the launcher should start it }.
    function Find-Python {
        $own = @(Get-ChildItem (Join-Path $env:LOCALAPPDATA "Programs\Python\Python3*\python.exe") -ErrorAction SilentlyContinue |
                 Sort-Object FullName -Descending | ForEach-Object { $_.FullName + "|" })
        foreach ($cand in (@("py|-3.13", "py|-3.12", "py|-3.11", "py|-3.10", "python|", "python3|") + $own)) {
            $exe, $flag = $cand -split "\|", 2
            if (-not ((Has $exe) -or (Test-Path $exe))) { continue }
            $arguments = @()
            if ($flag) { $arguments += $flag }
            $arguments += @("-c", "import sys; print(sys.executable) if sys.version_info >= (3, 10) else sys.exit(1)")
            $code, $out = Run-Quiet $exe $arguments
            # (The Microsoft Store's "python" placeholder fails here, which is what we want.)
            if ($code -eq 0 -and $out -and (Test-Path ($out.Trim()))) {
                if ($flag) { $launch = "py $flag" } else { $launch = '"' + $out.Trim() + '"' }
                return @{ Exe = $out.Trim(); Launch = $launch }
            }
        }
        return $null
    }

    function Latexmk-Works {
        if (-not (Has "latexmk")) { return $false }
        $code, $out = Run-Quiet "latexmk" @("--version")
        return ($code -eq 0 -and $out -match "Latexmk")
    }

    function Ghostscript-Found {
        if ((Has "gswin64c") -or (Has "gs")) { return $true }
        foreach ($base in (@($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ })) {
            if (Get-ChildItem (Join-Path $base "gs\gs*\bin\gswin*c.exe") -ErrorAction SilentlyContinue) { return $true }
        }
        return $false
    }

    function Claude-Found { (Has "claude") -or (Test-Path (Join-Path $ClaudeBin "claude.exe")) }

    # Ghostscript isn't in winget: use the official installer from Artifex's GitHub releases, silently.
    function Install-Ghostscript {
        try {
            $release = Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/ArtifexSoftware/ghostpdl-downloads/releases/latest"
            $asset = $release.assets | Where-Object { $_.name -like "*w64.exe" } | Select-Object -First 1
            if (-not $asset) { throw "the latest release has no Windows installer" }
            $exe = Join-Path ([IO.Path]::GetTempPath()) $asset.name
            Say "Downloading $($asset.name) from Artifex, Ghostscript's makers..."
            Invoke-WebRequest -UseBasicParsing -Uri $asset.browser_download_url -OutFile $exe
            # It runs with admin rights, so it must carry Artifex's valid code signature.
            $sig = Get-AuthenticodeSignature -FilePath $exe
            if ($sig.Status -ne "Valid" -or $sig.SignerCertificate.Subject -notmatch "Artifex Software") {
                Remove-Item $exe -ErrorAction SilentlyContinue
                throw "the download isn't signed by Artifex Software (signature: $($sig.Status)), so it wasn't run"
            }
            Say "Installing it (Windows asks for permission)..."
            Start-Process -FilePath $exe -ArgumentList "/S" -Verb RunAs -Wait
            Remove-Item $exe -ErrorAction SilentlyContinue
        } catch {
            Warn "Couldn't install Ghostscript ($_). Get it from https://ghostscript.com/releases/gsdnld.html, then run this again."
        }
    }

    # Tectonic: one program, in Latex-Copilot's own bin folder, so it needs no admin rights.
    $TectonicVersion = "0.17.0"
    $TectonicSha256 = "f61ce51f0b0ade1015b7de7ef368541c5424e9756ecbd0d7af97d6d48030845f"
    function Install-Tectonic {
        try {
            $zip = Join-Path ([IO.Path]::GetTempPath()) "tectonic-$TectonicVersion.zip"
            Bold "Downloading Tectonic $TectonicVersion (about 25 MB)..."
            Invoke-WebRequest -UseBasicParsing -OutFile $zip -Uri ("https://github.com/tectonic-typesetting/tectonic/releases/download/" +
                "tectonic%40$TectonicVersion/tectonic-$TectonicVersion-x86_64-pc-windows-msvc.zip")
            if ((Get-FileHash -Algorithm SHA256 $zip).Hash -ne $TectonicSha256) {
                Remove-Item $zip -ErrorAction SilentlyContinue
                throw "the download isn't the published one (its checksum differs), so it wasn't installed"
            }
            New-Item -ItemType Directory -Force -Path $BinDir | Out-Null
            $unpack = Join-Path ([IO.Path]::GetTempPath()) ("tectonic-" + [guid]::NewGuid().ToString("N"))
            Expand-Archive -Path $zip -DestinationPath $unpack
            Copy-Item -Force (Join-Path $unpack "tectonic.exe") (Join-Path $BinDir "tectonic.exe")
            Remove-Item -Recurse -Force $unpack, $zip -ErrorAction SilentlyContinue
            Add-UserPath $BinDir
            Say "Tectonic installed: $(Join-Path $BinDir 'tectonic.exe')"
        } catch {
            Warn "Couldn't install Tectonic ($_). Run this again, or choose Full."
        }
    }

    # Python: with winget, or else python.org's installer, just for this user (no admin rights).
    $PythonVersion = "3.13.14"
    function Install-Python {
        if (Has "winget") {
            Winget-Install "Python.Python.3.13" "Python"
            if (Find-Python) { return }
        }
        try {
            $arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "amd64" }
            $exe = Join-Path ([IO.Path]::GetTempPath()) "python-$PythonVersion-$arch.exe"
            Bold "Downloading Python $PythonVersion from python.org..."
            Invoke-WebRequest -UseBasicParsing -OutFile $exe -Uri "https://www.python.org/ftp/python/$PythonVersion/python-$PythonVersion-$arch.exe"
            $sig = Get-AuthenticodeSignature -FilePath $exe
            if ($sig.Status -ne "Valid" -or $sig.SignerCertificate.Subject -notmatch "Python Software Foundation") {
                Remove-Item $exe -ErrorAction SilentlyContinue
                throw "the download isn't signed by the Python Software Foundation (signature: $($sig.Status)), so it wasn't run"
            }
            Say "Installing Python (just for you, so Windows doesn't need to ask)..."
            Start-Process -FilePath $exe -Wait -ArgumentList @("/quiet", "InstallAllUsers=0", "PrependPath=1", "Include_launcher=1",
                "InstallLauncherAllUsers=0", "Include_test=0")
            Remove-Item $exe -ErrorAction SilentlyContinue
            Refresh-Path
        } catch {
            Warn "Couldn't install Python ($_). Get it from https://www.python.org/downloads/, then run this again."
        }
    }

    function Winget-Install([string]$id, [string]$what) {
        if (-not (Has "winget")) {
            Warn "winget (Windows' package manager) isn't available here, so install $what yourself (see the README), or run this again and choose Quick."
            return
        }
        Say "winget install --id $id"
        $saved = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        & winget install --id $id --exact --accept-package-agreements --accept-source-agreements
        $code = $LASTEXITCODE
        $ErrorActionPreference = $saved
        if ($code -ne 0) { Warn "winget couldn't install $what (code $code). You can install it yourself and run this again." }
        Refresh-Path
    }

    # ------------------------------------------------------------------ uninstall
    $Shortcuts = @([Environment]::GetFolderPath("Programs"), [Environment]::GetFolderPath("Desktop")) |
        Where-Object { $_ } | ForEach-Object { Join-Path $_ "Latex-Copilot.lnk" }
    if ($Uninstall) {
        if (Test-Path $Prefix) { Remove-Item -Recurse -Force $Prefix }
        foreach ($lnk in $Shortcuts) { if (Test-Path $lnk) { Remove-Item -Force $lnk } }
        Remove-UserPath $BinDir
        Write-Host "latex-copilot removed. (Its logs and deleted-file backups are in $env:USERPROFILE\.cache\latex-copilot if you want those gone too.)"
        return
    }

    Bold "Latex-Copilot installer (Windows)"
    if (-not $SkipPrereqs -and -not $AssumeYes) {
        Say "This sets up Latex-Copilot and what it needs. It asks a few questions: press Enter to take the"
        Say "suggested answer. It takes a few minutes. If Windows asks whether to allow changes, choose Yes."
    }
    Refresh-Path

    # ------------------------------------------------------------------ the app's files
    $Src = $null
    if ($env:LATEX_COPILOT_SOURCE -and (Test-Path (Join-Path $env:LATEX_COPILOT_SOURCE "latex_copilot\app.py"))) {
        $Src = (Resolve-Path $env:LATEX_COPILOT_SOURCE).Path
    } elseif ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot "latex_copilot\app.py"))) {
        $Src = $PSScriptRoot
    } else {
        $url = if ($env:LATEX_COPILOT_SOURCE) { $env:LATEX_COPILOT_SOURCE } else { "https://github.com/$Repo/archive/$Ref.zip" }
        Bold "Downloading Latex-Copilot..."
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ("latex-copilot-" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile (Join-Path $tmp "source.zip")
        } catch {
            throw "Couldn't download $url. Check your internet connection. (If the repository is private: git clone it, then double-click install.cmd in that folder.)"
        }
        Expand-Archive -Path (Join-Path $tmp "source.zip") -DestinationPath $tmp
        $Src = Get-ChildItem $tmp -Directory | Where-Object { Test-Path (Join-Path $_.FullName "latex_copilot\app.py") } |
               Select-Object -First 1 -ExpandProperty FullName
        if (-not $Src) { throw "The download doesn't contain the app." }
    }

    # ------------------------------------------------------------------ what it needs
    if (-not $SkipPrereqs) {
        # Which AI: Claude needs Claude Code; any other is connected in the app, with nothing to install.
        $AI = $env:LATEX_COPILOT_AI
        if ($env:LATEX_COPILOT_NO_CLAUDE -eq "1") { $AI = "other" }
        if (-not $AI) {
            if (Claude-Found) { $AI = "claude" }
            else {
                $n = Choose "Which AI will you use in Latex-Copilot?" @(
                    "Claude, with your Claude account (Pro, Max, Team or Enterprise)",
                    "Another one: ChatGPT, Gemini, Mistral, DeepSeek, OpenRouter, or a model on this computer. You connect it in Latex-Copilot.") 1
                $AI = @("", "claude", "other")[$n]
            }
        }
        # Which TeX, if there's none: Tectonic (small, no admin rights) or MiKTeX.
        $Tex = $env:LATEX_COPILOT_TEX
        if (-not $Tex) {
            if ((Has "latexmk") -or (Has "tectonic")) { $Tex = "have" }
            else {
                $n = Choose "Latex-Copilot needs TeX, which turns LaTeX into PDF. Which would you like?" @(
                    "Quick: Tectonic. About 25 MB, ready in a minute. It downloads what each document needs the first time it compiles.",
                    "Full: MiKTeX, the standard TeX for Windows, with Strawberry Perl. About 1 GB; Windows asks for permission.",
                    "Neither for now") 1
                $Tex = @("none", "quick", "full", "none")[$n]
            }
        }

        Write-Host ""
        Bold "Getting what Latex-Copilot needs..."
        if (-not (Find-Python)) {
            if (Ask "Python 3.10 or newer is needed (Latex-Copilot is written in it). Install Python?") { Install-Python }
        }
        if ($Tex -eq "quick") { Install-Tectonic }
        if ($Tex -eq "full") {
            Say "MiKTeX fetches extra LaTeX packages when a document needs them."
            Winget-Install "MiKTeX.MiKTeX" "MiKTeX"
        }
        if (Has "initexmf") {
            # MiKTeX: install missing packages automatically, instead of asking in a pop-up the app can't show.
            $null = Run-Quiet "initexmf" @("--set-config-value=[MPM]AutoInstall=1")
        }
        if ((Has "latexmk") -and -not (Latexmk-Works) -and -not (Has "perl")) {
            Say "latexmk (which compiles documents) needs Perl."
            if (Ask "Install Strawberry Perl with winget?") { Winget-Install "StrawberryPerl.StrawberryPerl" "Strawberry Perl" }
        }
        if (-not (Ghostscript-Found)) {
            Say "Ghostscript lets Latex-Copilot rebuild a PDF as LaTeX (Import a PDF)."
            if (Ask "Install Ghostscript from ghostscript.com? Windows asks for permission.") { Install-Ghostscript }
        }
        if (-not (Claude-Found) -and $AI -eq "claude") {
            Say "Claude Code is Anthropic's free program that connects Latex-Copilot to your Claude account."
            if (Ask "Install Claude Code with Anthropic's official installer?") {
                & powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://claude.ai/install.ps1 | iex"
                Add-UserPath $ClaudeBin           # the official installer doesn't add it to PATH itself
            }
        }
    }

    # ------------------------------------------------------------------ sign in to Claude
    # Now, while there's a console (Latex-Copilot can also do it later from its chat panel).
    $claudeExe = $null
    $found = Get-Command claude -ErrorAction SilentlyContinue
    if ($found) { $claudeExe = $found.Source } elseif (Test-Path (Join-Path $ClaudeBin "claude.exe")) { $claudeExe = Join-Path $ClaudeBin "claude.exe" }
    if ($claudeExe -and $env:CI -ne "true") {
        $code, $out = Run-Quiet $claudeExe @("auth", "status")
        if ($code -ne 0) {
            Say "Latex-Copilot uses your Claude account (Pro, Max, Team or Enterprise)."
            if (Ask "Sign in to Claude now? It opens your browser.") {
                $saved = $ErrorActionPreference
                $ErrorActionPreference = "Continue"
                & $claudeExe auth login
                $ErrorActionPreference = $saved
            }
        }
    }

    $py = Find-Python
    if (-not $py) {
        throw "Python 3.10 or newer is needed. Run this again and let it install Python, or get it from https://www.python.org/downloads/ and then run this again."
    }

    # ------------------------------------------------------------------ the app
    Bold "Installing Latex-Copilot..."
    $new = "$AppDir.new"
    if (Test-Path $new) { Remove-Item -Recurse -Force $new }
    New-Item -ItemType Directory -Path $new | Out-Null
    Copy-Item -Recurse (Join-Path $Src "latex_copilot") $new
    foreach ($f in @("README.md", "LICENSE", "THIRD_PARTY_NOTICES.md", "install.ps1", "install.cmd")) {
        $p = Join-Path $Src $f
        if (Test-Path $p) { Copy-Item $p $new }
    }
    Get-ChildItem $new -Recurse -Directory -Filter "__pycache__" | Remove-Item -Recurse -Force
    if (Test-Path $AppDir) { Remove-Item -Recurse -Force $AppDir }
    Move-Item $new $AppDir
    New-Item -ItemType Directory -Force -Path $BinDir | Out-Null

    # The launcher names no user folders literally (%LOCALAPPDATA%), so it works whatever the user name is.
    $run = $py.Launch
    if ($run.StartsWith('"' + $env:LOCALAPPDATA, [StringComparison]::OrdinalIgnoreCase)) {
        $run = '"%LOCALAPPDATA%' + $run.Substring($env:LOCALAPPDATA.Length + 1)
    }
    $lines = @(
        "@echo off",
        "rem Latex-Copilot launcher (created by install.ps1)",
        "setlocal",
        'set "PYTHONPATH=%LOCALAPPDATA%\latex-copilot\app;%PYTHONPATH%"',
        "$run -X utf8 -m latex_copilot %*"
    )
    Set-Content -Path $Launcher -Value $lines -Encoding ASCII
    Add-UserPath $BinDir
    # Latex-Copilot used to be called tex-annotator: remove that version (its logs and deleted-file backups stay).
    $old = Join-Path $env:LOCALAPPDATA "tex-annotator"
    if (Test-Path $old) {
        Remove-Item -Recurse -Force $old
        Remove-UserPath (Join-Path $old "bin")
        Say "Removed the previous version (tex-annotator)."
    }
    Say "app:     $AppDir"
    Say "command: $Launcher  (using $($py.Exe))"

    # The app icon: Start-menu and desktop shortcuts that ask for the project folder and open the browser.
    # They run pythonw, which has no console window.
    $pyw = Join-Path (Split-Path $py.Exe) "pythonw.exe"
    if (Test-Path $pyw) {
        $wsh = New-Object -ComObject WScript.Shell
        foreach ($path in $Shortcuts) {
            $lnk = $wsh.CreateShortcut($path)
            $lnk.TargetPath = $pyw
            $lnk.Arguments = '-X utf8 "' + (Join-Path $AppDir "latex_copilot\launch.pyw") + '"'
            $lnk.WorkingDirectory = $env:USERPROFILE
            $lnk.IconLocation = (Join-Path $AppDir "latex_copilot\static\icon.ico") + ",0"
            $lnk.Description = "Latex-Copilot: a LaTeX editor with Claude built in"
            $lnk.Save()
        }
        Say "app icon: Latex-Copilot, in the Start menu and on the desktop"
    } else {
        Warn "There's no pythonw.exe next to $($py.Exe), so no Start-menu icon; the latex-copilot command works all the same."
    }
    Write-Host ""

    Bold "Checking the setup..."
    $saved = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & $Launcher --check
    $checked = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = $saved
    Write-Host ""
    Bold "Done. Next time, start Latex-Copilot from the Start menu or the desktop icon; it asks which folder to work in."
    Say "Or open a new terminal and run:  cd path\to\your\latex\project ; latex-copilot"
    Say "To rebuild a PDF as LaTeX:  latex-copilot path\to\file.pdf"
    if (-not $checked) {
        Say "Something above is still missing. Run this installer again, or install it yourself (see the README)."
    }

    # Start it now, the way the icon does (not on CI).
    $icon = $Shortcuts | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($icon -and $env:CI -ne "true") {
        Write-Host ""
        if (Ask "Start Latex-Copilot now?") {
            Start-Process -FilePath $icon
            Say "It asks which folder to work in (or make a new one there), then opens in your browser,"
            Say "where it asks which AI to use if none is set up yet. You can close this window."
        }
    }
} @args
