param([Parameter(Mandatory)][ValidateSet('lint', 'test')][string]$Task)

$missing = @('PSScriptAnalyzer', 'Pester') | Where-Object {
    -not (Get-Module -ListAvailable $_)
}
if ($missing) {
    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
    Set-PSRepository PSGallery -InstallationPolicy Trusted
    Install-Module $missing -Scope CurrentUser -Force
}

if ($Task -eq 'lint') {
    $findings = Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
    $findings | Format-Table RuleName, Severity, ScriptName, Line, Message -AutoSize | Out-String -Width 200
    if ($findings) { exit 1 }
}
else {
    $result = Invoke-Pester -Path ./tests/Proctor.Tests.ps1 -Output Detailed -PassThru
    if ($result.FailedCount -gt 0) { exit 1 }
}
