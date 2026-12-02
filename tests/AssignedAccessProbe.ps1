param(
    [Parameter(Mandatory)][string]$UserName,
    [Parameter(Mandatory)][string]$KioskUrl,
    [Parameter(Mandatory)][string]$Result
)

$ErrorActionPreference = 'Stop'
try {
    $bridge = Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_AssignedAccess'
    $configuration = [Net.WebUtility]::HtmlDecode($bridge.Configuration)
    [xml]$xml = $configuration
    $accounts = @($xml.SelectNodes("//*[local-name()='Account']") | ForEach-Object { $_.InnerText })
    $apps = @($xml.SelectNodes("//*[local-name()='KioskModeApp']"))
    if ($accounts -notcontains $UserName) { throw "Assigned Access does not name $UserName." }
    if (-not @($apps | Where-Object { $_.GetAttribute('ClassicAppArguments', 'http://schemas.microsoft.com/AssignedAccess/2021/config').Contains($KioskUrl) }).Count) {
        throw 'Assigned Access does not name the kiosk URL.'
    }
    Set-Content -LiteralPath $Result -Value 'ok'
}
catch {
    Set-Content -LiteralPath $Result -Value ($_ | Out-String)
    exit 1
}
