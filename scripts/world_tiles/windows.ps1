# Run from the private installation after creating its Python environment and source folder.
$ErrorActionPreference = 'Stop'
$root = (Get-Item "$PSScriptRoot\..\..").FullName
$python = Join-Path $root 'env\Scripts\pythonw.exe'
foreach ($file in @($python, "$root\source\focus.json", "$root\web\bundle.js")) {
    if (!(Test-Path -LiteralPath $file)) { throw "Missing $file" }
}

$shell = New-Object -ComObject WScript.Shell
function New-AtlasShortcut([string]$folder, [string]$name, [string]$action) {
    $file = Join-Path ([Environment]::GetFolderPath($folder)) "$name.lnk"
    $link = $shell.CreateShortcut($file)
    if ($link.TargetPath -and $link.TargetPath -ne $python) { throw "Shortcut in use at $file" }
    $link.TargetPath = $python
    $link.Arguments = "-B -m scripts.world_tiles.spiral $action"
    $link.WorkingDirectory = $root
    $link.IconLocation = "$env:SystemRoot\System32\shell32.dll,13"
    $link.Save()
}
New-AtlasShortcut Desktop 'Openballern Atlas' panel
New-AtlasShortcut Startup 'Openballern Atlas Worker' run
Start-Process -FilePath $python -WorkingDirectory $root -ArgumentList '-B -m scripts.world_tiles.spiral run'
