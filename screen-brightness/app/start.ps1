# Compiles the app in memory and opens it. Needs only what ships with Windows.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
try {
    # Both files start with "using" lines, so those are gathered at the top.
    $lines = 'App.cs', 'Monitors.cs' | ForEach-Object { [IO.File]::ReadAllLines("$PSScriptRoot\$_") }
    $usings = $lines | Where-Object { $_ -match '^using ' } | Select-Object -Unique
    $code = $lines | Where-Object { $_ -notmatch '^using ' }
    Add-Type -TypeDefinition (($usings + $code) -join "`n") -ReferencedAssemblies `
        PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Core, System.Xml,
        UIAutomationTypes, UIAutomationProvider
    [Program]::Start("$PSScriptRoot\window.xaml")
} catch {
    [void][Windows.MessageBox]::Show("Screen Brightness couldn't start.`n`n$_", 'Screen Brightness')
    exit 1
}