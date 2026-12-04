# The student's shell on editions without Assigned Access. It replaces Explorer,
# so there is no taskbar, Start menu or desktop behind the exam.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$EdgePath,
    [Parameter(Mandatory)][string]$KioskUrl
)

$session = (Get-Process -Id $PID).SessionId
while ($true) {
    try {
        # Edge does not retry a page that failed to load, and at boot it can
        # start before the kiosk server answers.
        Invoke-WebRequest -Uri "${KioskUrl}state" -UseBasicParsing -TimeoutSec 5 | Out-Null
        $edge = Start-Process -FilePath $EdgePath -PassThru `
            -ArgumentList "--kiosk $KioskUrl --edge-kiosk-type=fullscreen --no-first-run"
        $edge.WaitForExit()
        # A leftover Edge process takes over the next launch, which then exits.
        Get-Process -Name msedge -ErrorAction SilentlyContinue |
            Where-Object { $_.SessionId -eq $session } |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }
    catch {
        Write-Verbose $_.Exception.Message
    }
    Start-Sleep -Seconds 1
}
